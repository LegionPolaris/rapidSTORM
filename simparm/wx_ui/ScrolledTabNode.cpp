/* wxWidgets must be included first in Windows due to conflicts with Boost's
 * handling of windows.h. */
#include <wx/aui/auibook.h>

#include "simparm/wx_ui/ScrolledTabNode.h"
#include <wx/textdlg.h>
#include "simparm/wx_ui/WindowNode.h"
#include <boost/lambda/construct.hpp>
#include <boost/lambda/lambda.hpp>
#include <boost/lambda/bind.hpp>
#include "simparm/wx_ui/lambda.h"
#include "simparm/wx_ui/gui_thread.h"
#include "simparm/wx_ui/ScrolledWindowNode.h"
#include <stdexcept>
#include <set>

namespace simparm {
namespace wx_ui {

namespace bl = boost::lambda;

/* The options window on a page: the ScrolledWindow, which may sit below a
 * wrapper panel. */
static ScrolledWindow* find_scrolled_window( wxWindow* w ) {
    if ( ! w ) return NULL;
    ScrolledWindow* sw = dynamic_cast<ScrolledWindow*>(w);
    if ( sw ) return sw;
    for ( wxWindowList::compatibility_iterator node = w->GetChildren().GetFirst(); node; node = node->GetNext() ) {
        ScrolledWindow* found = find_scrolled_window( node->GetData() );
        if ( found ) return found;
    }
    return NULL;
}

class AUINotebook : public wxAuiNotebook {
    /* Pages the user closed. Their widgets are still referenced by the
     * backend's UI nodes (a stopped job keeps posting updates until it is
     * gone), so they are only hidden here and deleted in delete_page, once
     * their node is removed. */
    std::set<wxWindow*> parked;

    void user_closes_page( wxAuiNotebookEvent& ev ) {
        ev.Veto();
        int i = ev.GetSelection();
        if ( i == wxNOT_FOUND || i < 0 || size_t(i) >= GetPageCount() ) return;
        wxWindow* page = GetPage(i);
        ScrolledWindow* sw = find_scrolled_window( page );
        RemovePage(i);
        page->Hide();
        parked.insert( page );
        if ( sw ) sw->close();
    }

public:
    AUINotebook( boost::shared_ptr<Window> parent )
        : wxAuiNotebook( *parent, wxID_ANY ) 
    {
        Bind( wxEVT_AUINOTEBOOK_PAGE_CLOSE, &AUINotebook::user_closes_page, this );
    }
    void delete_page( boost::shared_ptr<Window> window ) {
        for (size_t i = 0; i < GetPageCount(); ++i) 
            if ( GetPage(i) == *window ) {
                DeletePage(i);
                return;
            }
        wxWindow* page = *window;
        if ( page && parked.erase( page ) ) page->Destroy();
    }
    void delete_all_pages() {
        while ( GetPageCount() > 0u ) {
            DeletePage( GetPageCount() - 1 );
        }
    }
};

void ScrolledTabNode::initialization_finished() {
    run_in_GUI_thread(
        *bl::constant( window.window ) =
        *bl::constant( notebook ) =
        bl::bind( bl::new_ptr<AUINotebook>(), InnerNode::get_parent_window() ) );
    InnerNode::add_full_width_line( window );
}

static void add_tab(
    boost::shared_ptr<AUINotebook*> notebook,
    boost::shared_ptr<Window> window,
    wxString name
) {
    bool success = (*notebook)->AddPage( *window, name, true );
    if (!success) {
        throw std::logic_error("Unable to add a page to the notebook");
    }
}

void ScrolledTabNode::add_entry_line( LineSpecification& ) { throw std::logic_error("Entry cannot be a direct child of tab group"); }
void ScrolledTabNode::add_full_width_line( WindowSpecification& w ) {
    run_in_GUI_thread( boost::bind( &add_tab, notebook, w.window, wxString( w.name.c_str(), wxConvUTF8 ) ) );
    w.removal_instructions.push_back( 
        bl::bind( &AUINotebook::delete_page, *bl::constant(notebook), w.window ) );
}
void ScrolledTabNode::add_full_width_sizer( SizerSpecification& w ) {
    throw std::logic_error("Sizer cannot be a direct child of tab group");
}

NodeHandle ScrolledTabNode::create_object( std::string name ) {
    boost::shared_ptr<WindowNode> window( new TopWindowNode(shared_from_this(), "Outer") );
    return NodeHandle( new ScrolledWindowNode( window, name ) );
}

NodeHandle ScrolledTabNode::create_group( std::string name ) {
    return create_object(name);
}

/* Find the window holding the job options on a notebook page. A page that
 * shows a running job has none, and a page's options window may sit below
 * a wrapper panel. */
static ScrolledWindow* find_config_window( wxWindow* w ) {
    if ( ! w ) return NULL;
    ScrolledWindow* sw = dynamic_cast<ScrolledWindow*>(w);
    if ( sw && sw->has_config() ) return sw;
    for ( wxWindowList::compatibility_iterator node = w->GetChildren().GetFirst(); node; node = node->GetNext() ) {
        ScrolledWindow* found = find_config_window( node->GetData() );
        if ( found ) return found;
    }
    return NULL;
}

void ScrolledTabNode::rename_current_tab() {
    int selection = (*notebook)->GetSelection();
    if ( selection == wxNOT_FOUND )
        throw std::runtime_error( "No tab is selected." );
    wxString current = (*notebook)->GetPageText( selection );
    wxString name = wxGetTextFromUser( _("New name for this tab:"), _("Rename tab"), current );
    if ( ! name.IsEmpty() )
        (*notebook)->SetPageText( selection, name );
}

void ScrolledTabNode::serialize_current_tab( std::string filename ) {
    int selection = (*notebook)->GetSelection();
    if ( selection == wxNOT_FOUND )
        throw std::runtime_error( "No tab is selected. Open a job options tab first." );
    ScrolledWindow* sw = find_config_window( (*notebook)->GetPage( selection ) );
    if ( ! sw )
        throw std::runtime_error( "The selected tab shows a running job, not job options. Select a job options tab and try again." );
    sw->serialize( filename );
}

void ScrolledTabNode::close_all_tabs() {
    run_in_GUI_thread( bl::bind( &AUINotebook::delete_all_pages, *bl::constant( notebook ) ) );
}

}
}
