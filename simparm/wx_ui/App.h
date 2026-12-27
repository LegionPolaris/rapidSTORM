#ifndef DSTORM_DISPLAY_APP_H
#define DSTORM_DISPLAY_APP_H

#include <wx/wx.h>
#include <memory>
#include <set>

namespace simparm {
namespace wx_ui {

class App : public wxApp {
  private:
    DECLARE_EVENT_TABLE();
    bool quit_requested;
    void close_remaining_windows();
    void try_finish_quit();

  public:
    App();
    ~App();

    /** Command events sent to the App are interpreted as
     *  ost::Runnable objects to be run in the event queue. */
    bool OnInit();
    void OnIdle( wxIdleEvent& );
    void OnQuitCommand( wxCommandEvent& );

    /** Shut the whole program down: close every window, which stops the
     *  jobs, and let the main loop end once the last window is gone. */
    void request_quit();
    /** True once request_quit() was called: the windows are being closed
     *  because the program ends, not because the user closed them. */
    static bool is_quitting();
    int OnExit();
#ifdef __WXOSX__
    bool OSXOnShouldTerminate();
#endif
};

}
}

DECLARE_APP(simparm::wx_ui::App);

#endif
