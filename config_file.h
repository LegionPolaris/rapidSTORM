#include <wx/config.h>
#include <boost/filesystem/path.hpp>

namespace dStorm {

std::auto_ptr<wxConfig> get_wxConfig();
boost::filesystem::path initialization_file();
/** Options the user saved as the default job (empty path if there is no home). */
boost::filesystem::path user_default_file();
boost::filesystem::path program_data_path();

}
