#include <wx/config.h>

#include "config_file.h"
#include "installation-directory.h"
#include <boost/filesystem/operations.hpp>
#include <stdlib.h>
#include <iostream>

#include "config.h"

#define QUOTE(str) #str
#define EXPAND_AND_QUOTE(str) QUOTE(str)

namespace dStorm {

std::auto_ptr<wxConfig> get_wxConfig() {
    return std::auto_ptr<wxConfig>(  new wxConfig(wxT(PACKAGE_TARNAME EXPAND_AND_QUOTE(PACKAGE_MAJOR_VERSION) ))  );
}

boost::filesystem::path program_data_path() {
    /* Relocatable installations (e.g. a macOS .app bundle) point here. */
    if ( const char* env_dir = getenv("RAPIDSTORM_DATA_DIR") )
        return boost::filesystem::path(env_dir);

    boost::filesystem::path result(CONFIG_FILE_DIR);

    std::auto_ptr<wxConfig> config( get_wxConfig() );
    wxString new_prefix;
    if ( config->Read(wxT("InstallationPrefix"), &new_prefix) ) {
        boost::filesystem::path old_prefix(PREFIX);
        boost::filesystem::path::iterator i = result.begin(), j = old_prefix.begin();
        while ( j != old_prefix.end() && i != result.end() ) { 
            if ( *i != *j )
                std::cerr << "Error in localizing config file: datadir is not a subdirectory of prefix" << std::endl; 
            ++i, ++j; 
        }
        boost::filesystem::path rerooted = boost::filesystem::path( std::string(new_prefix.utf8_str()) );
        while ( i != result.end() ) rerooted /= *i++;
        result = rerooted;
    }
    return result;
}

boost::filesystem::path user_default_file() {
    if ( const char* home = getenv("HOME") )
        return boost::filesystem::path(home) / "Library" / "Application Support" / "rapidSTORM" / "default-settings.txt";
    return boost::filesystem::path();
}

boost::filesystem::path initialization_file() {
    /* Options saved with Job > "Save as default options" win over the shipped file. */
    boost::filesystem::path user = user_default_file();
    if ( ! user.empty() && boost::filesystem::exists( user ) ) return user;
    return program_data_path() / "dstorm-config.txt";
}

}
