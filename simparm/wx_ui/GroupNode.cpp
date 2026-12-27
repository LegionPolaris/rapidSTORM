/* wxWidgets must be included first in Windows due to conflicts with Boost's
 * handling of windows.h. */
#include <wx/panel.h>
#include <wx/sizer.h>
#include <wx/stattext.h>
#include <wx/settings.h>
#include <wx/dcbuffer.h>
#include <wx/graphics.h>

#include "simparm/wx_ui/GroupNode.h"
#include "simparm/wx_ui/lambda.h"
#include "simparm/wx_ui/gui_thread.h"

namespace simparm {
namespace wx_ui {

static wxColour blend( const wxColour& from, const wxColour& to, double t ) {
    return wxColour(
        from.Red() + (to.Red() - from.Red()) * t,
        from.Green() + (to.Green() - from.Green()) * t,
        from.Blue() + (to.Blue() - from.Blue()) * t );
}

/* The rounded, bordered panel that holds a group. It paints its own
 * background, so the corners show the page behind them. Children
 * created after it inherit its fill colour. */
class Card : public wxPanel {
    wxColour outer, fill, border;

    void on_paint( wxPaintEvent& ) {
        wxAutoBufferedPaintDC dc( this );
        dc.SetBackground( wxBrush( outer ) );
        dc.Clear();
        wxGraphicsContext* gc = wxGraphicsContext::Create( dc );
        if ( gc ) {
            wxSize s = GetClientSize();
            gc->SetBrush( wxBrush( fill ) );
            gc->SetPen( wxPen( border ) );
            gc->DrawRoundedRectangle( 0.5, 0.5, s.x - 1, s.y - 1, 10 );
            delete gc;
        }
    }

public:
    Card( wxWindow* parent ) : wxPanel( parent, wxID_ANY ) {
        SetBackgroundStyle( wxBG_STYLE_PAINT );
        outer = parent->GetBackgroundColour();
        if ( ! outer.IsOk() ) outer = wxSystemSettings::GetColour( wxSYS_COLOUR_BTNFACE );
        wxColour text = wxSystemSettings::GetColour( wxSYS_COLOUR_WINDOWTEXT );
        if ( wxSystemSettings::GetAppearance().IsDark() )
            fill = blend( outer, text, 0.07 );
        else
            fill = wxSystemSettings::GetColour( wxSYS_COLOUR_LISTBOX );
        border = blend( fill, text, 0.14 );
        SetBackgroundColour( fill );
        Bind( wxEVT_PAINT, &Card::on_paint, this );
    }
};

static void make_card( boost::shared_ptr<Window> card, boost::shared_ptr<Window> parent ) {
    *card = new Card( *parent );
}

static void finish_card(
    boost::shared_ptr<Window> card,
    boost::shared_ptr< wxSizer* > children_sizer,
    wxString description
) {
    wxWindow* panel = *card;
    wxBoxSizer* column = new wxBoxSizer( wxVERTICAL );
    if ( ! description.empty() ) {
        wxStaticText* header = new wxStaticText( panel, wxID_ANY, description.Upper() );
        wxFont font = header->GetFont();
        font.SetPointSize( std::max( 9, font.GetPointSize() - 2 ) );
        font.SetWeight( wxFONTWEIGHT_BOLD );
        header->SetFont( font );
        header->SetForegroundColour( wxSystemSettings::GetColour( wxSYS_COLOUR_GRAYTEXT ) );
        column->Add( header, 0, wxLEFT | wxRIGHT | wxTOP, 12 );
    }
    column->Add( *children_sizer, 1, wxEXPAND | wxALL, 10 );
    panel->SetSizer( column );
}

GroupNode::GroupNode( boost::shared_ptr<Node> n, std::string name )
: InnerNode(n, name), card( new Window() )
{
    run_in_GUI_thread( boost::bind( &make_card, card, n->get_parent_window() ) );
}

void GroupNode::initialization_finished() {
    GUIHandle<wxSizer> children_sizer = sizer.create_sizer();
    run_in_GUI_thread( boost::bind( &finish_card, card, children_sizer,
        wxString( description.c_str(), wxConvUTF8 ) ) );
    window.window = card;
    window.section = true;
    // TODO: Dirty hack needs to be replaced by connection to backend
    if ( description == "Output options" ) window.proportion = 1;
    bind_visibility_group( card );
    InnerNode::add_full_width_line( window );
}

void GroupNode::add_entry_line( LineSpecification& l ) {
    bind_visibility_group( l.label );
    bind_visibility_group( l.contents );
    bind_visibility_group( l.adornment );
    sizer.add_entry_line( l );
}
void GroupNode::add_full_width_line( WindowSpecification& w ) {
    bind_visibility_group( w.window );
    sizer.add_full_width_line( w );
}

boost::function0<void> GroupNode::get_relayout_function() {
    return boost::function0<void>((
        bl::bind( &wxWindow::Layout, *bl::constant(card) ),
        bl::bind( get_parent_relayout_function() )
    ));
}

}
}
