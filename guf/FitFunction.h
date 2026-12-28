#ifndef DSTORM_GUF_FITFUNCTION_H
#define DSTORM_GUF_FITFUNCTION_H

#include "guf/Spot.h"
#include "nonlinfit/AbstractFunction.h"

namespace dStorm {
namespace fit_window { class Plane; }
namespace guf {

class FitFunction {
  public:
    virtual ~FitFunction() {}
    virtual nonlinfit::AbstractFunction<double>* abstract_function() = 0;
    /** Replace the fitted data by the given plane. The plane must have the
     *  same window width as the plane this function was created for. */
    virtual void set_plane( const fit_window::Plane& ) = 0;
    virtual double highest_residue(Spot& spot) const = 0;
    virtual double r_value(Spot center, Spot width, double constant_background) const = 0;
};

}
}

#endif
