#ifndef DSTORM_MAXIMUMIMAGE_H
#define DSTORM_MAXIMUMIMAGE_H

#include "output/OutputSource.h"
#include <memory>

namespace dStorm {
namespace output {

/** Maximum-intensity projection of the input frames, written as an image
 *  next to the other outputs. Added for the macOS port. */
std::auto_ptr< output::OutputSource > make_maximum_image_source();

}
}
#endif
