#define DSTORM_MAXIMUMIMAGE_CPP
#include "outputs/MaximumImage.h"
#include "output/Output.h"
#include "output/OutputBuilder.h"
#include "output/FileOutputBuilder.h"
#include "engine/Image.h"
#include "engine/Input.h"
#include "simparm/FileEntry.h"
#include <memory>
#include <algorithm>

#include "image/iterator.h"
#include "display/Manager.h"
#include "display/store_image.h"
#include "display/display_normalized.hpp"
#include "image/Image.hpp"
#include "image/extend.h"

namespace dStorm {
namespace output {

/** Keeps the brightest value each pixel reached over the whole stack and
 *  stores it, normalized, when the job ends: the classic "max projection"
 *  of a dSTORM acquisition, which shows the structure the blinking
 *  molecules outline. */
class MaximumImage : public Output {
    std::string filename;
    typedef dStorm::Image<unsigned short,2> Image;
    Image image;
    image::MetaInfo<2>::Resolutions resolution;

    void store_results_( bool success );
  public:
    class Config;

    MaximumImage(const Config &config);
    ~MaximumImage();

    void announceStormSize(const Announcement &a) OVERRIDE;
    RunRequirements announce_run(const RunAnnouncement&);
    void receiveLocalizations(const EngineResult&);

    const char *getName() { return "MaximumImage"; }

    void check_for_duplicate_filenames
            (std::set<std::string>& present_filenames)
        { insert_filename_with_check( filename, present_filenames ); }
};

class MaximumImage::Config {
  public:
    BasenameAdjustedFileEntry outputFile;
    Config();

    static std::string get_name() { return "MaximumImage"; }
    static std::string get_description() { return "Maximum intensity projection"; }
    static simparm::UserLevel get_user_level() { return simparm::Beginner; }

    void attach_ui( simparm::NodeHandle at ) { outputFile.attach_ui( at ); }
};

MaximumImage::Config::Config()
: outputFile("ToFile", "Write maximum projection to", "-mip.tif")
{
    outputFile.setHelp("The brightest value of each camera pixel over all frames, "
                       "written as a normalized greyscale image next to the other outputs.");
}

MaximumImage::MaximumImage( const Config &config )
: filename(config.outputFile()) {}

MaximumImage::~MaximumImage() {}

void
MaximumImage::receiveLocalizations(const EngineResult& er) {
    if ( ! er.source ) return;
    engine::Image2D::const_iterator i = er.source->plane(0).begin();
    for (Image::iterator j = image.begin(); j != image.end(); j++, i++)
        if ( *i > *j ) *j = *i;
}

void MaximumImage::store_results_( bool )
{
    if (filename != "" ) {
        display::Change c(1);
        c.do_clear = true;
        c.clear_image.background = dStorm::Pixel::Black();
        display_normalized( c, extend( image, dStorm::Image<unsigned short,display::Image::Dim>() ) );
        for (int i = 0; i < 2; ++i)
            if ( resolution[i].is_initialized() )
                c.resize_image.pixel_sizes[i] = *resolution[i];
        display::store_image(filename, c);
    }
}

MaximumImage::RunRequirements MaximumImage::announce_run( const RunAnnouncement& )
{
    image.fill(0);
    return RunRequirements();
}

void MaximumImage::announceStormSize(const Announcement &a)
{
    boost::shared_ptr<const engine::InputTraits> t = a.input_image_traits;
    if (!t) {
        throw std::runtime_error("Input images are not passed to the output "
                + Config::get_description() + ", but are required");
    }
    image = Image(t->image(0).size, 0 * camera::frame);
    resolution = t->image(0).image_resolutions();
}

std::auto_ptr< output::OutputSource > make_maximum_image_source() {
    return std::auto_ptr< output::OutputSource >( new FileOutputBuilder< MaximumImage::Config, MaximumImage >() );
}

}
}
