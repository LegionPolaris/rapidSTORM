#ifndef SIMPARM_WX_UI_SCROLLEDWINDOWNODE_H
#define SIMPARM_WX_UI_SCROLLEDWINDOWNODE_H

#include <wx/scrolwin.h>
#include "simparm/wx_ui/WindowNode.h"
#include "simparm/wx_ui/GUIHandle.h"
#include "shell/JobFactory.h"

namespace simparm {
namespace wx_ui {

class ScrolledWindow : public wxScrolledWindow {
    bool needs_fit_inside;
    boost::shared_ptr< dStorm::shell::JobFactory > config;
    boost::weak_ptr< dStorm::Job > job;
public:
    ScrolledWindow( wxWindow* parent )
        /* Vertical only: a form never scrolls sideways, and with both
         * directions the vertical scrollbar's width showed up as a
         * horizontal scrollbar. */
        : wxScrolledWindow( parent, wxID_ANY, wxDefaultPosition, wxDefaultSize, wxVSCROLL ),
          needs_fit_inside(false) {}
    /* Closing the tab: a job shown on it is stopped and the job options
     * are released. The widgets stay until the backend lets go of them. */
    void close();
    bool Destroy();
    void mark_fit_inside();
    void do_fit_inside();
    void set_main_config( boost::shared_ptr< dStorm::shell::JobFactory > m ) { config = m; job.reset(); }
    void set_job( boost::shared_ptr< dStorm::Job > m ) { config.reset(); job = m; }
    bool has_config() const { return config.get() != NULL; }
    void serialize( std::string filename ) { if ( config ) config->serialize( filename ); }
};

class SectionList;

class ScrolledWindowNode : public WindowNode {
    boost::shared_ptr<Node> outer_window;
    GUIHandle< ScrolledWindow > scrolled_window;
    /* The list of the page's sections, left of the scrolled window.
     * Selecting one scrolls to its card. */
    GUIHandle< SectionList > sidebar;
    boost::shared_ptr<bool> sidebar_valid;
    /* The one child of the scrolled window; all option widgets live on
     * it. Scrolling then moves a single native view instead of every
     * widget, which keeps scrolling smooth on macOS. */
    boost::shared_ptr<Window> content;
    virtual boost::shared_ptr<Window> create_window();
public:
    ScrolledWindowNode( boost::shared_ptr<Node> n, std::string name ) 
        : WindowNode(n, name), outer_window(n), sidebar_valid( new bool(true) ) {
        set_self_growing();
    }
    void set_description( std::string d ) OVERRIDE {
        outer_window->set_description(d);
        WindowNode::set_description(d);
    }
    void initialization_finished() OVERRIDE;
    boost::shared_ptr< Window > get_parent_window() OVERRIDE { return content; }
    void add_full_width_line( WindowSpecification& w ) OVERRIDE;
    NodeHandle create_trigger( std::string name ) OVERRIDE {
        if (name == "Run") {
            return outer_window->create_trigger(name);
        } else {
            return WindowNode::create_trigger(name);
        }
    }
    boost::function0<void> get_relayout_function() ;
    void set_config( boost::shared_ptr< dStorm::shell::JobFactory > );
    void stop_job_on_ui_detachment( boost::shared_ptr<dStorm::Job> );
};

}
}

#endif
