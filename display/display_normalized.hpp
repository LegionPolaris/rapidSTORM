#ifndef DSTORM_DISPLAYDATASOURCE_H
#define DSTORM_DISPLAYDATASOURCE_H

#include "display/DataSource.h"
#include <algorithm>
#include <vector>

namespace dStorm {
namespace display {

template <class PixelType>
void display_normalized(
    Change& result,
    const dStorm::Image<PixelType,Image::Dim>& i
) 
{
    typename dStorm::Image<PixelType,Image::Dim>::PixelPair p = i.minmax();
    /* One hot pixel or cosmic ray would set the top of the range and leave
     * the rest of the picture dark: the top is the brightest 0.01 % of the
     * pixels instead (at least ten of them), which saturate. */
    {
        std::vector<PixelType> v(i.begin(), i.end());
        const size_t n = v.size();
        if (n > 100) {
            const size_t drop = std::max<size_t>(10, n / 10000);
            std::nth_element(v.begin(), v.begin() + (n - drop), v.end());
            const PixelType top = v[n - drop];
            if (top > p.first) p.second = top;
        }
    }
    result.do_resize = true;
    result.resize_image.size = i.sizes();
    result.resize_image.keys.clear();
    result.resize_image.keys.push_back(
        KeyDeclaration("ADC", "A/D counts per pixel", 256) );
    result.do_change_image = true;
    result.image_change.new_image = i.template normalize<uint8_t>(p).template convert<dStorm::Pixel>();
    result.make_linear_key( p );
}

}
}

#endif
