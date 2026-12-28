#ifndef FIT_WINDOW_CUT_REGION_OF_INTEREST_H
#define FIT_WINDOW_CUT_REGION_OF_INTEREST_H

#include <set>

#include "engine/Image.h"
#include "engine/InputTraits.h"
#include "fit_window/Config.h"
#include "fit_window/Plane.h"
#include "fit_window/Optics.h"

namespace dStorm {
namespace fit_window {

class FitWindowCutter {
  public:
    FitWindowCutter(const Config& c, const dStorm::engine::InputTraits& traits,
            std::set<int> desired_fit_window_widths, int fit_window_width_slack);

    /** Cut the fit windows for all planes around position. The returned
     *  stack is owned by this object and is overwritten by the next call. */
    PlaneStack& cut_region_of_interest(
        const dStorm::engine::ImageStack& image,
        const Spot& position);

  private:
    std::vector<std::unique_ptr<Optics>> optics;
    std::set<int> desired_fit_window_widths;
    int fit_window_width_slack;
    /* Storage reused between spots. */
    PlaneStack planes;
    traits::Projection::ROI roi_buffer;
    std::vector<dStorm::engine::StormPixel> pixel_buffer;
    std::vector<float> value_buffer;

    void cut_region_of_interest(
        const Optics& optics,
        const dStorm::engine::Image2D& image,
        const dStorm::engine::Image2D& background,
        const Spot& position,
        Plane& result);
};

}
}

#endif
