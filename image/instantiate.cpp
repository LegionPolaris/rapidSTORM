#include "image/Image.h"
#include "image/constructors.h"

namespace dStorm {

#define INSTANTIATIONS(t,n) \
    template Image<t,n>::Image(); \
    template Image<t,n>::~Image(); \
    template Image<t,n>::Image( Image<t,n>::Size, frame_index ); \
    template Image<t,n> Image<t,n>::deep_copy() const; \
    template void Image<t,n>::fill(t);

INSTANTIATIONS(unsigned short,2);
INSTANTIATIONS(unsigned int,2);
INSTANTIATIONS(unsigned short,3);
INSTANTIATIONS(unsigned int,3);

}
