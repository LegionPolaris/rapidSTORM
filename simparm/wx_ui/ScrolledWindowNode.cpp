/* wxWidgets must be included first in Windows due to conflicts with Boost's
 * handling of windows.h. */
#include <wx/sizer.h>
#include <wx/panel.h>
#include <wx/listbox.h>
#include <vector>
#include <algorithm>

#include "simparm/wx_ui/ScrolledWindowNode.h"
#include <boost/lambda/construct.hpp>
#include <boost/lambda/lambda.hpp>
#include <boost/lambda/bind.hpp>
#include <boost/bind/bind.hpp>
#include "simparm/wx_ui/gui_thread.h"

namespace simparm {
namespace wx_ui {

namespace bl = boost::lambda;

void ScrolledWindow::close() {
    config.reset();
    boost::shared_ptr< dStorm::Job > my_job = job.lock();
    if ( my_job ) my_job->stop();
    job.reset();
}

bool ScrolledWindow::Destroy() {
    close();
    return true;
}

void ScrolledWindow::mark_fit_inside() { 
    needs_fit_inside = true; 
    run_in_GUI_thread( bl::bind( &ScrolledWindow::do_fit_inside, this ), 1 );
}

void ScrolledWindow::do_fit_inside() { 
    if ( needs_fit_inside ) { FitInside(); Layout(); needs_fit_inside = false; }
}

/* The sidebar: one row per section card on the page. It stays hidden
 * until the first section arrives, so pages without sections (a running
 * job with plain entries) keep their full width. */
class SectionList : public wxListBox {
    ScrolledWindow* target;
    std::vector< boost::shared_ptr<Window> > anchors;
    boost::shared_ptr<bool> valid;

    void selected( wxCommandEvent& ev ) {
        int i = ev.GetSelection();
        if ( i < 0 || i >= int(anchors.size()) || ! target ) return;
        wxWindow* anchor = *anchors[i];
        if ( ! anchor ) return;
        int unit_x = 1, unit_y = 1;
        target->GetScrollPixelsPerUnit( &unit_x, &unit_y );
        /* The anchor's position is relative to the content panel, which
         * is what the scrolled window moves, so it is a virtual position. */
        target->Scroll( -1, anchor->GetPosition().y / std::max( 1, unit_y ) );
    }

public:
    SectionList( wxWindow* parent, boost::shared_ptr<bool> valid )
        : wxListBox( parent, wxID_ANY, wxDefaultPosition, wxDefaultSize, 0, NULL, wxLB_SINGLE | wxBORDER_NONE ),
          target(NULL), valid(valid)
    {
        SetMinSize( wxSize( 170, -1 ) );
        Bind( wxEVT_LISTBOX, &SectionList::selected, this );
    }
    ~SectionList() { *valid = false; }
    void set_target( ScrolledWindow* t ) { target = t; }

    void add_section( std::string name, boost::shared_ptr<Window> anchor ) {
        Append( wxString( name.c_str(), wxConvUTF8 ) );
        anchors.push_back( anchor );
        if ( ! IsShown() ) {
            Show();
            GetParent()->Layout();
        }
    }
    void remove_section( boost::shared_ptr<Window> anchor ) {
        for ( size_t i = 0; i < anchors.size(); ++i )
            if ( anchors[i] == anchor ) {
                Delete( i );
                anchors.erase( anchors.begin() + i );
                break;
            }
        if ( anchors.empty() && IsShown() ) {
            Hide();
            GetParent()->Layout();
        }
    }
};

static void make_scrolled_window( 
    boost::shared_ptr< ScrolledWindow* > sw,
    boost::shared_ptr< SectionList* > sidebar,
    boost::shared_ptr<bool> sidebar_valid,
    boost::shared_ptr< Window > window_view,
    boost::shared_ptr< Window > content_view,
    boost::shared_ptr< Window > parent_window
) {
    /* The holder is what the page sees: the sidebar and the scrolled
     * window side by side. */
    wxPanel* holder = new wxPanel( *parent_window, wxID_ANY );
    *sidebar = new SectionList( holder, sidebar_valid );
    *sw = new ScrolledWindow( holder );
    (*sw)->SetScrollRate( 0, 5 );
    (*sidebar)->set_target( *sw );
    (*sidebar)->Hide();
    wxPanel* content = new wxPanel( *sw, wxID_ANY );
    wxBoxSizer* box = new wxBoxSizer( wxVERTICAL );
    box->Add( content, 1, wxEXPAND );
    (*sw)->SetSizer( box );
    wxBoxSizer* row = new wxBoxSizer( wxHORIZONTAL );
    row->Add( *sidebar, 0, wxEXPAND );
    row->Add( *sw, 1, wxEXPAND );
    holder->SetSizer( row );
    *window_view = holder;
    *content_view = content;
}

static void set_content_sizer( boost::shared_ptr<Window> content, boost::shared_ptr<wxSizer*> grid ) {
    wxBoxSizer* padded = new wxBoxSizer( wxVERTICAL );
    padded->Add( *grid, 1, wxEXPAND | wxALL, 12 );
    static_cast<wxWindow*>(*content)->SetSizer( padded );
}

static void add_section( boost::shared_ptr< SectionList* > sidebar, boost::shared_ptr<bool> valid,
                         std::string name, boost::shared_ptr<Window> anchor ) {
    if ( *valid && *sidebar ) (*sidebar)->add_section( name, anchor );
}

static void remove_section( boost::shared_ptr< SectionList* > sidebar, boost::shared_ptr<bool> valid,
                            boost::shared_ptr<Window> anchor ) {
    if ( *valid && *sidebar ) (*sidebar)->remove_section( anchor );
}

boost::shared_ptr<Window> ScrolledWindowNode::create_window() {
    boost::shared_ptr<Window> window( new Window() );
    content.reset( new Window() );
    run_in_GUI_thread(
        boost::bind( &make_scrolled_window, scrolled_window, sidebar, sidebar_valid, window, content, InnerNode::get_parent_window() ) );
    return window;
}

void ScrolledWindowNode::initialization_finished() {
    outer_window->initialization_finished();
    window.window = create_window();
    /* The option grid goes on the content panel, not on the scrolled
     * window itself, which only holds the panel. */
    run_in_GUI_thread( boost::bind( &set_content_sizer, content, sizer.create_sizer() ) );
    InnerNode::add_full_width_line( window );
}

void ScrolledWindowNode::add_full_width_line( WindowSpecification& w ) {
    if ( w.section ) {
        run_in_GUI_thread( boost::bind( &add_section, sidebar, sidebar_valid, w.name, w.window ) );
        w.removal_instructions.push_back( boost::bind( &remove_section, sidebar, sidebar_valid, w.window ) );
    }
    WindowNode::add_full_width_line( w );
}

boost::function0<void> ScrolledWindowNode::get_relayout_function() {
    return boost::function0<void>((
        bl::bind( &ScrolledWindow::mark_fit_inside, *bl::constant(scrolled_window) ),
        bl::bind( get_parent_relayout_function() )
    ));
}

void ScrolledWindowNode::set_config( boost::shared_ptr< dStorm::shell::JobFactory > m ) {
    run_in_GUI_thread(
        bl::bind( &ScrolledWindow::set_main_config, *bl::constant(scrolled_window), m ) );
}

void ScrolledWindowNode::stop_job_on_ui_detachment( boost::shared_ptr< dStorm::Job > m ) {
    run_in_GUI_thread(
        bl::bind( &ScrolledWindow::set_job, *bl::constant(scrolled_window), m ) );
}

}
}
