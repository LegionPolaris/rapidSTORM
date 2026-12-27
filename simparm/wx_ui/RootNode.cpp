#ifdef HAVE_CONFIG_H
#include "config.h"
#endif
#include "simparm/wx_ui/RootNode.h"
#include "simparm/wx_ui/ScrolledTabNode.h"
#include "simparm/wx_ui/App.h"
#include <algorithm>
#include "GUIThread.h"
#include "simparm/wx_ui/VisibilityControl.h"
#include "simparm/wx_ui/lambda.h"
#include <wx/notebook.h>
#include <boost/smart_ptr/make_shared.hpp>
#include <wx/helpbase.h>
#include <wx/cshelp.h>
#include <wx/wxhtml.h>
#include <wx/msgdlg.h>
#include <wx/filedlg.h>
#include <wx/icon.h>
#include <wx/dnd.h>
#include <boost/algorithm/string/case_conv.hpp>
#include <fstream>
#include "simparm/wx_ui/gui_thread.h"
#include "config_file.h"
#include <boost/filesystem/operations.hpp>
#include <boost/filesystem/fstream.hpp>
#include <boost/lexical_cast.hpp>
#include <boost/utility/in_place_factory.hpp>
#include "alignment_fitter.h"
#include "shell/ReplayJob.h"
#include "simparm/wx_ui/Microscope_16.xpm"
#include "simparm/wx_ui/Microscope_24.xpm"
#include "simparm/wx_ui/Microscope_32.xpm"
#include "simparm/wx_ui/Microscope_48.xpm"
#include "simparm/wx_ui/Microscope_64.xpm"

namespace simparm {
namespace wx_ui {

class HelpResolver {
    std::auto_ptr<wxHtmlHelpController> help_controller;
    std::map< wxWindow*, std::string > context_help_ids;
    std::map< std::string, std::string > help_alias;

    boost::filesystem::path help_file() const {
        return dStorm::program_data_path() / "manual.zip";
    }

    void read_alias_table() {
        help_alias.clear();
        boost::filesystem::ifstream i(dStorm::program_data_path() / "alias.h");
        while ( i ) {
            std::string line;
            std::getline( i, line );
            if ( ! i || line == "" ) break;
            if ( line.substr(0,5) != "HELP_" ) continue;
            size_t separator = line.find("=");
            if ( separator == std::string::npos || separator < 5 ) continue;
            std::string help_id = line.substr(5, separator-5);
            std::string location = line.substr(separator+1);
            help_alias[ help_id ] = location;
        }
    }

    void init_help_controller()
    {
        if ( help_controller.get() ) return;
        help_controller.reset( new wxHtmlHelpController() );
        wxString book_name( (help_file().string()).c_str(), wxConvUTF8 );
        help_controller->AddBook( wxFileName( book_name ) );
        read_alias_table();
    }

public:
    HelpResolver() {}
    void associate_window_with_help( wxWindow* window, std::string help_id ) { 
        context_help_ids[window] = help_id; 
    }
    void show_help( wxWindow* window ) {
        std::string help_id = context_help_ids[window];
        if ( help_id != "" ) {
            init_help_controller();
            if ( help_id[0] == '#' ) help_id = help_id.substr(1);
            std::string help_location = help_alias[ help_id ];
            help_controller->Display( wxString(help_location.c_str(), wxConvUTF8) );
        } else
            wxMessageBox(_("There is no help for this element."));
    }
    void show_manual() { 
        init_help_controller();
        help_controller->DisplayContents(); 
    }
};

class RootFrame;

/** Files dropped anywhere on the main window. */
class FileDrop : public wxFileDropTarget {
    RootFrame& frame;
public:
    FileDrop( RootFrame& f ) : frame(f) {}
    bool OnDropFiles( wxCoord, wxCoord, const wxArrayString& files );
};

class RootFrame
: public wxFrame {
    boost::shared_ptr< Node > root_node;
    boost::shared_ptr< VisibilityControl > ul_control;
    wxBoxSizer *column;
    std::auto_ptr< dStorm::shell::JobMetaFactory > make_dstorm, make_alignment_fitter, make_replay_job;
    HelpResolver help;
    boost::shared_ptr< ScrolledTabNode > main_window;
    /* Shared with the RootNode, which may outlive this frame. Nulled in
     * the destructor so that late tasks can tell the frame is gone. */
    boost::shared_ptr< RootFrame* > self_storage;

    enum EventID {
        UL_BEGINNER, UL_INTERMEDIATE, UL_EXPERT,
        CONTEXT_HELP, MANUAL,
        SAVE_CONFIG, RENAME_TAB, SAVE_DEFAULT, RESET_DEFAULT,
        RAPIDSTORM_LOAD_CONFIG, RAPIDSTORM_MINIMAL, RAPIDSTORM_DEFAULT,
        ALIGNMENT_MINIMAL, ALIGNMENT_LOAD_CONFIG,
        REPLAY_MINIMAL, REPLAY_LOAD_CONFIG
    };

    void change_user_level( UserLevel l ) {
        ul_control->set_user_level( l );
    }
    void user_level_beginner(wxCommandEvent&) { change_user_level( Beginner ); }
    void user_level_intermediate(wxCommandEvent&) { change_user_level( Intermediate ); }
    void user_level_expert(wxCommandEvent&) { change_user_level( Expert ); }

    void context_help(wxCommandEvent&) { wxContextHelp contextHelp(this); }
    void show_manual(wxCommandEvent&) { help.show_manual(); }

    void show_help( wxHelpEvent& ev ) {
        wxWindow* w = dynamic_cast< wxWindow* >( ev.GetEventObject() );
        if ( w ) help.show_help( w );
    }

    void save_config(wxCommandEvent&) {
        wxFileDialog dialog(this, _("Set config file name"), wxT(""), wxT(""), wxT("*.txt"), wxFD_SAVE);
        int response = dialog.ShowModal();
        if ( response == wxID_OK ) {
            wxString file = dialog.GetPath();
            try {
                main_window->serialize_current_tab( std::string(file.utf8_str()) );
            } catch ( const std::exception& e ) {
                wxMessageBox( wxString( e.what(), wxConvUTF8 ), _("Could not save job options"), wxOK | wxICON_ERROR, this );
            }
        }
    }

    void rename_tab(wxCommandEvent&) {
        try {
            if ( main_window ) main_window->rename_current_tab();
        } catch ( const std::exception& e ) {
            wxMessageBox( wxString( e.what(), wxConvUTF8 ), _("Could not rename the tab"), wxOK | wxICON_ERROR, this );
        }
    }

    /* The options of the selected tab become the starting point of every new
     * job: the saved file is what initialization_file() returns from now on. */
    void save_default(wxCommandEvent&) {
        try {
            boost::filesystem::path file = dStorm::user_default_file();
            if ( file.empty() ) throw std::runtime_error( "No home directory to keep the defaults in." );
            boost::filesystem::create_directories( file.parent_path() );
            main_window->serialize_current_tab( file.string() );
            /* Defaults are about how to process, not which file: drop the
             * input file and output name so a new tab does not start on the
             * old data. */
            std::vector<std::string> kept;
            {
                boost::filesystem::ifstream in( file );
                std::string line;
                while ( std::getline( in, line ) )
                    if ( line.find( " in InputFile in value set " ) == std::string::npos &&
                         line.find( " in Basename in value set " ) == std::string::npos )
                        kept.push_back( line );
            }
            boost::filesystem::ofstream out( file );
            for ( std::vector<std::string>::const_iterator i = kept.begin(); i != kept.end(); ++i )
                out << *i << "\n";
            out.close();
            wxMessageBox( _("New job option tabs, including the one shown at start, now begin with these options."),
                          _("Default options saved"), wxOK | wxICON_INFORMATION, this );
        } catch ( const std::exception& e ) {
            wxMessageBox( wxString( e.what(), wxConvUTF8 ), _("Could not save the default options"), wxOK | wxICON_ERROR, this );
        }
    }

    void reset_default(wxCommandEvent&) {
        boost::filesystem::path file = dStorm::user_default_file();
        if ( ! file.empty() && boost::filesystem::exists( file ) ) {
            boost::filesystem::remove( file );
            wxMessageBox( _("rapidSTORM's own default options are used again for new jobs."), _("Default options reset"), wxOK | wxICON_INFORMATION, this );
        } else {
            wxMessageBox( _("No saved default options."), _("Default options"), wxOK | wxICON_INFORMATION, this );
        }
    }

public:
    /* A file dropped on the window: a settings file opens as a new job
     * options tab; an image stack opens a tab with the default options and
     * that file as input. */
    void open_dropped_file( std::string path ) {
        if ( ! make_dstorm.get() || ! main_window ) return;
        std::string ext = boost::filesystem::path( path ).extension().string();
        boost::algorithm::to_lower( ext );
        try {
            if ( ext == ".tif" || ext == ".tiff" || ext == ".sif" || ext == ".stk" || ext == ".ome" ) {
                boost::filesystem::path tmp = boost::filesystem::temp_directory_path() / boost::filesystem::unique_path( "rapidstorm-drop-%%%%%%%%.txt" );
                boost::filesystem::ofstream out( tmp );
                boost::filesystem::ifstream defaults( dStorm::initialization_file() );
                out << defaults.rdbuf();
                out << "\nin Input in MultiChannel in Channels in Channel1 in InputMethod in FileMethod in InputFile in value set " << path << "\n";
                out.close();
                manage_in_window( make_dstorm->create_config( tmp.string(), main_window ) );
                boost::filesystem::remove( tmp );
            } else {
                manage_in_window( make_dstorm->create_config( path, main_window ) );
            }
        } catch ( const std::exception& e ) {
            wxMessageBox( wxString( e.what(), wxConvUTF8 ), _("Could not open the dropped file"), wxOK | wxICON_ERROR, this );
        }
    }
private:

    void load_config_rapidstorm(wxCommandEvent&) { load_config( *make_dstorm ); }
    void load_config_alignment(wxCommandEvent&) { load_config( *make_alignment_fitter ); }
    void load_config_replay(wxCommandEvent&) { load_config( *make_replay_job ); }

    void load_config( const dStorm::shell::JobMetaFactory& f ) {
        wxFileDialog dialog(this, _("Choose config file"), wxT(""), wxT(""), wxT("*.txt"), wxFD_OPEN | wxFD_FILE_MUST_EXIST);
        int response = dialog.ShowModal();
        if ( response == wxID_OK ) {
            wxString file = dialog.GetPath();
            manage_in_window( f.create_config( std::string(file.utf8_str()), main_window ) );
        }
    }

    void make_rapidstorm_minimal(wxCommandEvent&) { 
        manage_in_window( make_dstorm->create_config(main_window) );
    }

    void make_alignment_minimal(wxCommandEvent&) { 
        manage_in_window( make_alignment_fitter->create_config(main_window) );
    }

    void make_replay_minimal(wxCommandEvent&) { 
        manage_in_window( make_replay_job->create_config(main_window) );
    }

    void make_rapidstorm_default(wxCommandEvent&) { 
        manage_in_window( make_dstorm->create_config( dStorm::initialization_file().string(), main_window ) );
    }

    void manage_in_window( std::auto_ptr< dStorm::shell::JobFactory > p ) {
        ScrolledWindowNode* sw = dynamic_cast< ScrolledWindowNode* >( p->config_user_interface_handle().get() );
        assert( sw );
        sw->set_config( boost::shared_ptr< dStorm::shell::JobFactory >(p) );
    }

public:
    static wxString get_title() {
        std::stringstream s;
        s << PACKAGE_NAME << " " << PACKAGE_MAJOR_VERSION << "." << PACKAGE_MINOR_VERSION;
        return wxString( s.str().c_str(), wxConvUTF8 );
    }
    /* The preferred 800x1000 window does not fit on a laptop screen, and
     * the Run button at the bottom ends up below the screen edge. */
    static wxSize initial_size() {
        wxRect usable = wxGetClientDisplayRect();
        return wxSize( std::min( 960, usable.GetWidth() ), std::min( 1000, usable.GetHeight() ) );
    }
    RootFrame( boost::shared_ptr<Node> root_node, boost::shared_ptr< VisibilityControl > vc,
               boost::shared_ptr< RootFrame* > self_storage )
        : wxFrame( NULL, wxID_ANY, get_title(), wxDefaultPosition, initial_size() ),
          root_node( root_node ), 
          ul_control( vc ),
          column( new wxBoxSizer(wxVERTICAL) ),
          self_storage( self_storage )
    {
        wxMenuBar* menu = new wxMenuBar();

        wxMenu* menu_new = new wxMenu();

        wxMenu* rapidSTORM = new wxMenu();
        rapidSTORM->Append( RAPIDSTORM_MINIMAL, _("Minimal") );
        rapidSTORM->Append( RAPIDSTORM_DEFAULT, _("Default") );
        rapidSTORM->Append( RAPIDSTORM_LOAD_CONFIG, _("From &file ...") );
        menu_new->AppendSubMenu( rapidSTORM, _("&Localization") );

        wxMenu* replay_job = new wxMenu();
        replay_job->Append( REPLAY_MINIMAL, _("Minimal") );
        replay_job->Append( REPLAY_LOAD_CONFIG, _("From &file ...") );
        menu_new->AppendSubMenu( replay_job, _("&Replay") );

        wxMenu* alignment_fitter = new wxMenu();
        alignment_fitter->Append( ALIGNMENT_MINIMAL, _("Minimal") );
        alignment_fitter->Append( ALIGNMENT_LOAD_CONFIG, _("From &file ...") );
        menu_new->AppendSubMenu( alignment_fitter, _("&Alignment fitter") );

        menu_new->AppendSeparator();
        menu_new->Append( SAVE_CONFIG, _("&Save ...") );
        menu_new->Append( RENAME_TAB, _("&Rename tab ...") );
        menu_new->AppendSeparator();
        menu_new->Append( SAVE_DEFAULT, _("Save as &default options") );
        menu_new->Append( RESET_DEFAULT, _("Reset default options") );
        menu->Append( menu_new, _("&Job") );

        typedef std::map< UserLevel, wxMenuItem* > MenuItemMap;
        MenuItemMap ul_menu_items;
        wxMenu* user_level = new wxMenu();
        ul_menu_items[Beginner] = user_level->AppendRadioItem( UL_BEGINNER, _("Beginner") );
        ul_menu_items[Intermediate] = user_level->AppendRadioItem( UL_INTERMEDIATE, _("Intermediate") );
        ul_menu_items[Expert] = user_level->AppendRadioItem( UL_EXPERT, _("Expert") );
        menu->Append( user_level, _("User level") );
        wxMenuItem* current_ul = ul_menu_items[ ul_control->current_user_level() ];
        if ( current_ul ) 
            current_ul->Check(); 
        else {
            for (MenuItemMap::const_iterator i = ul_menu_items.begin(); i != ul_menu_items.end(); ++i)
                if ( i->second ) i->second->Check(false);
        }

        wxMenu* help = new wxMenu();
        help->Append( MANUAL, _("Manual") );
        help->Append( CONTEXT_HELP, _("What's this?") );
        menu->Append( help, _("Help") );

        SetMenuBar( menu );

        wxIconBundle icons;
        icons.AddIcon( wxIcon(Microscope_16_xpm) );
        icons.AddIcon( wxIcon(Microscope_24_xpm) );
        icons.AddIcon( wxIcon(Microscope_32_xpm) );
        icons.AddIcon( wxIcon(Microscope_48_xpm) );
        icons.AddIcon( wxIcon(Microscope_64_xpm) );
        SetIcons( icons );

        SetSizer(column);
        SetDropTarget( new FileDrop( *this ) );
    }


    void add_window( wxWindow* window ) {
        column->Add( window, 1, wxEXPAND );
        Layout();
    }

    void set_main_config( dStorm::JobConfig* config, boost::shared_ptr<ScrolledTabNode> main_window ) {
        this->main_window = main_window;
        this->make_dstorm.reset( new dStorm::shell::JobMetaFactory( std::auto_ptr<dStorm::JobConfig>(config) ) );
        this->make_alignment_fitter.reset( new dStorm::shell::JobMetaFactory( make_alignment_fitter_config() ) );
        this->make_replay_job.reset( new dStorm::shell::JobMetaFactory( dStorm::shell::make_replay_job() ) );
        manage_in_window( make_dstorm->create_config( dStorm::initialization_file().string(), main_window ) );
    }

    void attach_context_help( wxWindow* window, std::string context_help_id ) 
        { help.associate_window_with_help( window, context_help_id ); }

    void is_closed( wxCloseEvent& ev ) {
        if ( ! ev.CanVeto() ) {
            Destroy();
        } else {
            ev.Veto();
            /* Closing the main window means leaving the program: without
             * it there is no way to start another job. Running jobs are
             * stopped first, since deleting their tabs while they still
             * post updates to the widgets crashes; the application closes
             * this window again once they are gone. The frame itself is
             * destroyed by the RootNode once the job nodes have let go. */
            if ( dStorm::GUIThread::get_singleton().count_jobs() > 0 ) {
                wxGetApp().request_quit();
                return;
            }
            if ( main_window ) main_window->close_all_tabs();
            main_window.reset();
            root_node.reset();
            wxGetApp().request_quit();
        }
    }

    DECLARE_EVENT_TABLE();
};

bool FileDrop::OnDropFiles( wxCoord, wxCoord, const wxArrayString& files ) {
    for ( size_t i = 0; i < files.GetCount(); ++i )
        frame.open_dropped_file( std::string( files[i].utf8_str() ) );
    return true;
}

BEGIN_EVENT_TABLE(RootFrame, wxFrame)
    EVT_MENU(RENAME_TAB, RootFrame::rename_tab)
    EVT_MENU(SAVE_DEFAULT, RootFrame::save_default)
    EVT_MENU(RESET_DEFAULT, RootFrame::reset_default)
    EVT_MENU(UL_BEGINNER, RootFrame::user_level_beginner)
    EVT_MENU(UL_INTERMEDIATE, RootFrame::user_level_intermediate)
    EVT_MENU(UL_EXPERT, RootFrame::user_level_expert)
    EVT_MENU(CONTEXT_HELP, RootFrame::context_help)
    EVT_MENU(MANUAL, RootFrame::show_manual)
    EVT_MENU(RAPIDSTORM_LOAD_CONFIG, RootFrame::load_config_rapidstorm)
    EVT_MENU(REPLAY_LOAD_CONFIG, RootFrame::load_config_replay)
    EVT_MENU(ALIGNMENT_LOAD_CONFIG, RootFrame::load_config_alignment)
    EVT_MENU(SAVE_CONFIG, RootFrame::save_config)
    EVT_MENU(RAPIDSTORM_MINIMAL, RootFrame::make_rapidstorm_minimal)
    EVT_MENU(RAPIDSTORM_DEFAULT, RootFrame::make_rapidstorm_default)
    EVT_MENU(ALIGNMENT_MINIMAL, RootFrame::make_alignment_minimal)
    EVT_MENU(REPLAY_MINIMAL, RootFrame::make_replay_minimal)
    EVT_HELP(wxID_ANY, RootFrame::show_help)
    EVT_CLOSE(RootFrame::is_closed)
END_EVENT_TABLE()

static void create_root_frame( 
    boost::shared_ptr<Node> root_node, 
    boost::shared_ptr<RootFrame*> frame_storage,
    boost::shared_ptr<VisibilityControl> vc,
    boost::shared_ptr<Window> root_window_view
) {
    *frame_storage = new RootFrame(root_node, vc, frame_storage);
    *root_window_view = *frame_storage;
}

static void destroy_frame( boost::shared_ptr<RootFrame*> frame ) {
    if ( *frame ) (*frame)->Destroy();
}

RootNode::RootNode( ) 
: my_frame( new RootFrame*(NULL) ),
  window_view( new Window() ),
  vc( new VisibilityControl() ),
  protocol( NULL )
{
}

RootNode::~RootNode() {
    run_in_GUI_thread( boost::bind( &destroy_frame, my_frame ) );
    logfile.reset();
    if ( logfile_name ) {
        remove( *logfile_name );
    }
}

void RootNode::initialization_finished() {
    run_in_GUI_thread(
        boost::bind( &create_root_frame, shared_from_this(), my_frame, vc, window_view ) );
}

boost::shared_ptr<RootNode> RootNode::create( const dStorm::JobConfig& c, boost::optional<std::string> logfile ) {
    boost::shared_ptr<RootNode> rv( new RootNode() );
    if ( logfile ) {
        rv->logfile_name = *logfile;
        rv->logfile = boost::in_place( logfile->c_str() );
        rv->protocol = ProtocolNode( rv->logfile.get_ptr() );
    }
    rv->initialization_finished();
    boost::shared_ptr< ScrolledTabNode > main_part( new ScrolledTabNode( rv, "ScrolledTabNode" ) );
    main_part->initialization_finished();

    run_in_GUI_thread(
        bl::bind( &RootFrame::set_main_config, *bl::constant(rv->my_frame), 
            c.clone(), main_part ) );
    run_in_GUI_thread(
        bl::bind( &wxFrame::Show, *bl::constant(rv->my_frame), true ) );
    return rv;
}

void RootNode::add_entry_line( LineSpecification& ) { throw std::logic_error("Unexpected top level element"); }

static void register_main_window(
    boost::shared_ptr<RootFrame*> frame,
    boost::shared_ptr<Window> subwindow
) {
    if ( *frame ) (*frame)->add_window( *subwindow );
}

void RootNode::add_full_width_line( WindowSpecification& w ) {
    run_in_GUI_thread(
         boost::bind( &register_main_window, my_frame, w.window ) );
}

NodeHandle RootNode::create_object( std::string name ) {
    return NodeHandle( new WindowNode( shared_from_this(), name ) );
}

NodeHandle RootNode::create_group( std::string name ) {
    return NodeHandle( new WindowNode( shared_from_this(), name ) );
}

Node::Relayout RootNode::get_relayout_function() {
    throw std::logic_error("Root node reached in relayout, not implemented here, expected scrolled window child");
}

static void attach_context_help_to_frame( boost::shared_ptr<RootFrame*> frame, boost::shared_ptr<Window> window, std::string context_help_id ) {
    if ( *frame ) (*frame)->attach_context_help( *window, context_help_id );
}

void RootNode::attach_context_help( boost::shared_ptr<Window> window, std::string context_help_id ) {
    run_in_GUI_thread(
        boost::bind( &attach_context_help_to_frame, my_frame, window, context_help_id )
    );
}

void show_message( const Message& m, boost::shared_ptr<RootFrame*> parent ) {
    int style = wxOK;
    switch ( m.severity ) {
        case Message::Question: style |= wxICON_QUESTION; break;
        case Message::Debug:
        case Message::Info:     style |= wxICON_INFORMATION; break;
        case Message::Warning:  style |= wxICON_EXCLAMATION; break;
        case Message::Error:
        case Message::Critical: style |= wxICON_ERROR; break;
    }

    wxMessageDialog( *parent, 
        wxString(m.message.c_str(), wxConvUTF8),
        wxString(m.title.c_str(), wxConvUTF8),
        style, wxDefaultPosition ).ShowModal();
}

Message::Response RootNode::send( Message& m ) const {
    run_in_GUI_thread( boost::bind(&show_message, m, my_frame) );
    return Message::OKYes;
}

}
}
