#include "simparm/wx_ui/App.h"
#include "simparm/wx_ui/Window.h"
#include <wx/toplevel.h>
#include <vector>

#include "debug.h"
#include "GUIThread.h"

namespace simparm {
namespace wx_ui {

BEGIN_EVENT_TABLE(App, wxAppConsole)
    EVT_IDLE(App::OnIdle)
    /* The Quit item of the macOS application menu. Left unhandled, wx
     * ends the main loop at once and tears the windows down without close
     * events, so the jobs never get stopped and the process lingers. */
    EVT_MENU(wxID_EXIT, App::OnQuitCommand)
END_EVENT_TABLE()

App::App()
: quit_requested(false)
{
    /* The default display name is the executable's name, which shows up
     * in the macOS application menu as "Quit Rapidstorm-bin". */
    SetAppDisplayName( wxT("rapidSTORM") );
}

App::~App() {
}


bool App::OnInit()
{
    if ( !wxApp::OnInit() )
        return false;

    dStorm::GUIThread::get_singleton().perform_wx_tasks();
    return true;
}

void App::OnIdle(wxIdleEvent& ev) {
    DEBUG("Idling");
    dStorm::GUIThread::get_singleton().perform_wx_tasks();
    if ( quit_requested ) {
        try_finish_quit();
        ev.RequestMore();
    }
    DEBUG("Idled");
}

void App::close_remaining_windows() {
    /* Close() may destroy windows and alter the list, so work on a copy. */
    std::vector<wxWindow*> windows( wxTopLevelWindows.begin(), wxTopLevelWindows.end() );
    for ( std::vector<wxWindow*>::iterator i = windows.begin(); i != windows.end(); ++i )
        if ( ! wxPendingDelete.Member( *i ) ) {
            (*i)->Close( false );
        }
}

void App::OnQuitCommand( wxCommandEvent& ) {
    request_quit();
}

int App::OnExit() {
    /* Whatever ended the main loop, the windows are gone now, and with
     * them the tabs whose closing stops the jobs. A finished job without
     * automatic termination would otherwise wait forever for a tab that
     * no longer exists. */
    if ( quit_requested )
        dStorm::GUIThread::get_singleton().terminate_running_jobs();
    return wxApp::OnExit();
}

static bool quitting = false;
bool App::is_quitting() { return quitting; }

void App::request_quit() {
    if ( quit_requested ) return;
    quit_requested = true;
    quitting = true;
    dStorm::GUIThread::get_singleton().terminate_running_jobs();
    try_finish_quit();
}

void App::try_finish_quit() {
    /* A job that is still winding down keeps posting updates for its
     * widgets. Tearing the windows down under it would crash, so the
     * windows are closed once the last job is gone; OnIdle keeps trying. */
    if ( dStorm::GUIThread::get_singleton().count_jobs() > 0 ) return;
    close_remaining_windows();
}

#ifdef __WXOSX__
bool App::OSXOnShouldTerminate() {
    /* The main window vetoes its close while it winds its jobs down and is
     * destroyed once they are gone; the image windows follow. wxWidgets
     * ends the main loop by itself when the last window has been deleted,
     * and main() then exits with all threads joined. So decline the
     * immediate Cocoa termination, which would exit() under the running
     * job threads, and quit through the windows instead. */
    wxApp::OSXOnShouldTerminate();
    request_quit();
    return false;
}
#endif

}
}

IMPLEMENT_APP_NO_MAIN( simparm::wx_ui::App );
