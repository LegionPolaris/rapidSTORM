#ifndef DSTORM_GUF_FITFUNCTIONCREATOR_H
#define DSTORM_GUF_FITFUNCTIONCREATOR_H

#include <set>

#include "guf/Config.h"
#include "engine/InputPlane.h"
#include "guf/MultiKernelModel.h"
#include "fit_window/Plane.h"
#include "guf/FitFunction.h"

namespace dStorm {
namespace guf {

std::set<int> desired_fit_window_widths(const Config& config);

class FitFunctionFactory {
  public:
    static std::unique_ptr<FitFunctionFactory> create(
        const Config&, const engine::InputPlane&, int kernel_count);

    virtual ~FitFunctionFactory() {}
    virtual std::vector<bool> reduction_bitset() const = 0;
    virtual MultiKernelModel fit_position() = 0;
    virtual std::unique_ptr<FitFunction> create_function(
        const fit_window::Plane& plane, bool mle) = 0;
    /** Like create_function(), but keeps one function per window width and
     *  metric and re-uses it for later planes. The returned function stays
     *  owned by the factory and is valid until the next call with the same
     *  width and metric. This avoids allocating the function, its terms and
     *  its data copy for every spot. */
    virtual FitFunction* reuse_function(
        const fit_window::Plane& plane, bool mle) = 0;
    virtual Spot get_center() const = 0;
    virtual Spot get_width() const = 0;
    virtual double get_constant_background() const = 0;
};

}
}

#endif
