#include "fit_window/FitWindowCutter.h"

#include <boost/accumulators/accumulators.hpp>
#include <boost/accumulators/statistics/stats.hpp>
#include <boost/accumulators/statistics/weighted_variance.hpp>

#include "engine/Image.h"
#include <algorithm>
#include <cassert>
#include "fit_window/fit_position_out_of_range.h"

namespace dStorm {
namespace fit_window {

using namespace boost::accumulators;

FitWindowCutter::FitWindowCutter(const Config& c, const dStorm::engine::InputTraits& traits,
            std::set<int> desired_fit_window_widths, int fit_window_width_slack)
    : desired_fit_window_widths(desired_fit_window_widths), fit_window_width_slack(fit_window_width_slack) {
    auto window_size = Spot::Constant( quantity<si::length>( c.fit_window_size() ).value() * 1E6 );
    for (int i = 0; i < traits.plane_count(); ++i) {
        optics.emplace_back( new Optics(window_size, traits.plane(i)) );
    }
}

void FitWindowCutter::cut_region_of_interest(
    const Optics& optics,
    const dStorm::engine::Image2D& image,
    const dStorm::engine::Image2D& background,
    const Spot& position,
    Plane& result
) {
    const float background_part = 0.25;

    int highest_pixel_index = 0;

    result.optics = &optics;
    result.pixel_size = quantity<si::area>(optics.pixel_size(position)).value() * 1E12;
    result.has_per_pixel_background = background.is_valid();

    /* Initialize iteratively computed statistics */
    for (int d = 0; d < 2; ++d) {
        result.min_coordinate[d] = std::numeric_limits<double>::max();
        result.max_coordinate[d] = std::numeric_limits<double>::min();
    }
    result.integral = 0;
    result.window_width = -1;
    result.peak_intensity = 0;

    Optics::OptPixel window_width;
    if (optics.supports_guaranteed_row_width()) {
        int natural_width = optics.get_fit_window_width(position);
        for (int i = natural_width - fit_window_width_slack; i < natural_width + 2 + fit_window_width_slack; ++i) {
            if (desired_fit_window_widths.count(i) > 0) {
                result.window_width = i;
                window_width = i * camera::pixel;
            }
        }
    }

    optics.get_region_of_interest( position, window_width, roi_buffer );
    const traits::Projection::ROI& points = roi_buffer;

    if ( points.size() <= 0 ) 
        throw fit_position_out_of_range();

    result.points.clear();
    result.points.reserve( points.size() );
    /* Keep a list of the inserted pixels for the background quantile. The
     * conversion to photons is monotonic in the pixel value when the photon
     * response is positive, so the quantile can be taken over the raw pixels
     * and converted afterwards; otherwise fall back to the converted values. */
    const bool quantile_over_raw_pixels = optics.photon_response().value() > 0;
    pixel_buffer.clear();
    value_buffer.clear();
    for ( traits::Projection::ROI::const_iterator i = points.begin(); i != points.end(); ++i )
    {
        assert( image.contains( i->image_position ) );

        DataPoint data_point;
        for (int d = 0; d < 2; ++d) {
            double pos = quantity<si::length>(i->sample_position[d]).value() * 1E6;
            data_point.position[d] = pos;
            result.min_coordinate[d] = std::min( pos, result.min_coordinate[d] );
            result.max_coordinate[d] = std::max( pos, result.max_coordinate[d] );
        }

        double value = 
            std::max( 0.0, optics.absolute_in_photons( image( i->image_position ) * camera::ad_count ) );
        data_point.value = value;
        if (background.is_valid()) {
            data_point.background = std::max( 0.0, optics.absolute_in_photons( background( i->image_position ) * camera::ad_count ) );
            value = std::max(0.0, value - data_point.background);
        } else {
            data_point.background = 0;
            if (quantile_over_raw_pixels)
                pixel_buffer.push_back( image( i->image_position ) );
            else
                value_buffer.push_back(value);
        }
        result.integral += value;
        if ( value >= result.peak_intensity ) {
            highest_pixel_index = i - points.begin();
        }

        result.points.push_back(data_point);
    }

    if (!result.has_per_pixel_background) {
        if (quantile_over_raw_pixels) {
            assert( ! pixel_buffer.empty() );
            std::vector<dStorm::engine::StormPixel>::iterator qp = pixel_buffer.begin() + pixel_buffer.size() * background_part;
            std::nth_element( pixel_buffer.begin(), qp, pixel_buffer.end());
            result.background_estimate = std::max( 0.0, optics.absolute_in_photons( *qp * camera::ad_count ) );
        } else {
            assert( ! value_buffer.empty() );
            std::vector<float>::iterator qp = value_buffer.begin() + value_buffer.size() * background_part;
            std::nth_element( value_buffer.begin(), qp, value_buffer.end());
            result.background_estimate = *qp;
        }
    } else {
	result.background_estimate = 0;
    }

    accumulator_set<double, stats<tag::weighted_variance(lazy)>, double> acc[2];

    for (const DataPoint& point : result.points) {
        for (int dim = 0; dim < 2; ++dim) {
            double offset = point.position[dim] - result.points[highest_pixel_index].position[dim];
            double background_estimate = (result.has_per_pixel_background) ? point.background : result.background_estimate;
            double intensity_above_background = 
                std::max(0.0, double(point.value - background_estimate));
            acc[dim]( offset, weight = intensity_above_background );
        }
    }
    for (int dim = 0; dim < 2; ++dim)
        result.standard_deviation[dim] = sqrt( weighted_variance(acc[dim]) );
}

PlaneStack& FitWindowCutter::cut_region_of_interest(
    const dStorm::engine::ImageStack& image,
    const Spot& position) {
    planes.resize( image.plane_count() );
    for (int i = 0; i < image.plane_count(); ++i) {
        cut_region_of_interest(*optics[i], image.plane(i), image.background(i), position, planes[i]);
    }
    return planes;
}


}
}
