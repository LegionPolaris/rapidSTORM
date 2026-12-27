/* wxWidgets must be included first in Windows due to conflicts with Boost's
 * handling of windows.h. */
#include <wx/gbsizer.h>
#include <wx/statline.h>
#include <wx/sizer.h>

#include "simparm/wx_ui/Sizer.h"
#include "simparm/wx_ui/lambda.h"
#include "simparm/wx_ui/gui_thread.h"

namespace simparm {
namespace wx_ui {

static const int Border = 4;

Sizer::Sizer() : row( new int(0) ) {}

GUIHandle<wxSizer> Sizer::create_sizer() {
    GUIHandle<wxSizer> rv;
    run_in_GUI_thread( (
        *bl::constant( rv ) =
        *bl::constant( sizer ) =
            bl::bind( bl::new_ptr<wxGridBagSizer>() ),
        bl::bind( &wxGridBagSizer::SetEmptyCellSize, *bl::constant(sizer), wxSize(0,0) ),
        /* A wxGridBagSizer starts out with one column, and wxWidgets 3.x
         * silently refuses AddGrowableCol() for a column beyond that count,
         * so declare the three columns (label, contents, adornment) first.
         * Otherwise nothing grows and the whole page collapses to its
         * minimum width. */
        bl::bind( &wxGridBagSizer::SetCols, *bl::constant(sizer), 3 ),
        bl::bind( &wxGridBagSizer::AddGrowableCol, *bl::constant(sizer), 1, 0 )
    ) );
    return rv;
}

static void add_entry_line( 
    boost::shared_ptr<wxGridBagSizer*> sizer, 
    boost::shared_ptr<Window> label,
    boost::shared_ptr<Window> contents,
    boost::shared_ptr<Window> adornment,
    boost::shared_ptr<int> row
) {
    if ( *label )
        (*sizer)->Add( *label, wxGBPosition(*row,0), wxGBSpan(), wxALL | wxALIGN_CENTER_VERTICAL | wxALIGN_RIGHT, Border );
    if ( *adornment ) {
        (*sizer)->Add( *contents, wxGBPosition(*row,1), wxGBSpan(), wxGROW | wxALL, Border );
        (*sizer)->Add( *adornment, wxGBPosition(*row,2), wxGBSpan(), wxALIGN_CENTER | wxALL, Border );
    } else {
        (*sizer)->Add( *contents, wxGBPosition(*row,1), wxGBSpan(1,2), wxGROW | wxALL, Border );
    }
    (*sizer)->Layout();
    ++ *row;
}

static void add_full_width_line(
    boost::shared_ptr<wxGridBagSizer*> sizer, 
    boost::shared_ptr<Window> window,
    boost::shared_ptr<int> row,
    int proportion
) {
    (*sizer)->Add( *window, wxGBPosition(*row,0), wxGBSpan(1,3), wxGROW | wxEXPAND | wxBOTTOM, 8 );
    if ( proportion ) (*sizer)->AddGrowableRow( *row );
    (*sizer)->Layout();
    ++ *row;
}

static void add_action_line(
    boost::shared_ptr<wxGridBagSizer*> sizer,
    boost::shared_ptr<Window> contents,
    boost::shared_ptr<int> row
) {
    wxWindow* button = *contents;
    if ( ! button ) return;
    wxWindow* parent = button->GetParent();
    (*sizer)->Add( new wxStaticLine( parent ), wxGBPosition(*row,0), wxGBSpan(1,3), wxEXPAND );
    ++ *row;
    wxBoxSizer* bar = new wxBoxSizer( wxHORIZONTAL );
    bar->AddStretchSpacer( 1 );
    bar->Add( button, 0, wxALL, 10 );
    (*sizer)->Add( bar, wxGBPosition(*row,0), wxGBSpan(1,3), wxEXPAND );
    ++ *row;
    /* Not the default button: Return in a text field would then start
     * the job before the field has committed its value. */
    (*sizer)->Layout();
}

static void add_full_width_sizer(
    boost::shared_ptr<wxGridBagSizer*> sizer, 
    boost::shared_ptr<wxSizer*> child, 
    boost::shared_ptr<int> row,
    int proportion
) {
    (*sizer)->Add( *child, wxGBPosition(*row,0), wxGBSpan(1,3), wxGROW | wxEXPAND );
    if ( proportion ) (*sizer)->AddGrowableRow( *row );
    (*sizer)->Layout();
    ++ *row;
}

void Sizer::add_entry_line( LineSpecification& line ) {
    run_in_GUI_thread(
        boost::bind( &wx_ui::add_entry_line, sizer, line.label, line.contents, line.adornment, row ) );
}

void Sizer::add_full_width_line( WindowSpecification& w ) {
    run_in_GUI_thread(
        boost::bind( &wx_ui::add_full_width_line, sizer, w.window, row, w.proportion ) );
}

void Sizer::add_action_line( boost::shared_ptr<Window> contents ) {
    run_in_GUI_thread(
        boost::bind( &wx_ui::add_action_line, sizer, contents, row ) );
}

void Sizer::add_full_width_sizer( SizerSpecification& w ) {
    run_in_GUI_thread(
        boost::bind( &wx_ui::add_full_width_sizer, sizer, w.sizer, row, w.proportion ) );
}

boost::function0<void> Sizer::relayout_function() {
    return bl::bind( &wxSizer::Layout, *bl::constant(sizer) );
}

}
}

