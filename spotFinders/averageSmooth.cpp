#include "spotFinders/averageSmooth.h"
#include "engine/Image.h"

#include <cstdint>
#include <limits>
#include <vector>

using namespace dStorm::engine;

namespace dStorm {
namespace spotFinders {

namespace {

/* Reference implementation: ring-buffer box sum along one line, with the
 * first and last radius pixels taking the sum of the nearest complete
 * window. It is used for images or masks the fast path below does not
 * handle. */
template <typename InPix, typename OutPix>
void averageLine( const InPix *array, int step, int radius, 
                  int size, OutPix *target) 
{
    int width = radius*2+1;
    /* This array is a ring buffer for the original pixel
     * values, which must be removed from accum in sequence. */
    InPix removal[width];
    /* Ring buffer index. */
    int removal_index = 0;
    OutPix accum = 0;
    const InPix *scan = array;

    for (int i = 0; i < width; i++) {
        removal[removal_index] = *scan;
        accum += *scan;
        scan += step;
        removal_index++;
        size--;
    }
    removal_index = 0;
    for (int i = 0; i < radius+1; i++) {
        *target = accum;
        target += step;
    }

    while (size > 0) {
        accum += *scan;
        accum -= removal[removal_index];
        removal[removal_index] = *scan;
        *target = accum;

        removal_index++;
        if (removal_index >= width) removal_index = 0;
        target += step;
        scan += step;
        size--;
    }

    for (int i = 0; i < radius; i++) {
        *target = accum;
        target += step;
    }
}

template <typename InPix, typename OutPix>
void smoothByAverageReference(
    const Image<InPix,2>& input,
    Image<OutPix,2>& output,
    int xr, int yr )
{
    /* Accumulate in X direction */
    for (int y = 0; y < int(input.height_in_pixels()); y++)
        averageLine<InPix,OutPix>(
            input.ptr(0, y),
            input.get_offsets().x(),
            xr,
            input.width_in_pixels(),
            output.ptr(0, y) 
        );
    /* Accumulate in Y direction */
    for (int x = 0; x < int(output.width_in_pixels()); x++)
        averageLine<OutPix,OutPix>(
            output.ptr(x, 0),
            output.get_offsets().y(),
            yr, 
            output.height_in_pixels(), 
            output.ptr(x, 0) 
        );

    /* Divide by window size */
    const unsigned int norm = (2*xr+1)*(2*yr+1), sz = output.size_in_pixels();
    for (unsigned int i = 0; i < sz; i++)
        output[i] /= norm;
}

/* Exact unsigned division by a run-time constant d through one 64-bit
 * multiplication and a shift: q = (x * m) >> k with m = ceil(2^k / d).
 * Writing m * d = 2^k + e with 0 <= e < d and x = q * d + r, the product
 * x * m / 2^k equals q + (e * x + r * 2^k) / (d * 2^k), and the fraction is
 * below 1 whenever e * x < 2^k. Since e < d, the result is x / d for every
 * x with d * x < 2^k; `exact` records whether that holds up to max_x and
 * whether x * m fits into 64 bits. */
struct ExactDivider {
    uint64_t m;
    int k;
    bool exact;

    ExactDivider( uint64_t d, uint64_t max_x ) : m(0), k(47), exact(false) {
        if ( d == 0 ) return;
        const uint64_t two_to_k = uint64_t(1) << k;
        m = (two_to_k + d - 1) / d;
        exact = max_x <= (two_to_k - 1) / d
             && max_x <= std::numeric_limits<uint64_t>::max() / m;
    }

    uint64_t operator()( uint64_t x ) const { return (x * m) >> k; }
};

/* Row-oriented box filter: the X pass writes the row sums into a buffer
 * and the Y pass accumulates whole rows at once, so the inner loops run
 * over contiguous memory and vectorise. Each output pixel is the same
 * integer sum divided by the same mask size as in the reference
 * implementation, so the results are identical. */
template <typename InPix, typename OutPix>
bool smoothByAverageRows(
    const Image<InPix,2>& input,
    Image<OutPix,2>& output,
    int xr, int yr )
{
    const int W = input.width_in_pixels(), H = input.height_in_pixels();
    const int wx = 2*xr+1, wy = 2*yr+1;
    if ( xr < 0 || yr < 0 || W < wx || H < wy ) return false;
    if ( input.get_offsets().x() != 1 || output.get_offsets().x() != 1 ) return false;
    if ( output.width_in_pixels() != W || output.height_in_pixels() != H ) return false;

    const uint64_t norm = uint64_t(wx) * uint64_t(wy);
    const uint64_t max_sum = norm * uint64_t(std::numeric_limits<InPix>::max());
    if ( max_sum > std::numeric_limits<OutPix>::max() ) return false;
    const ExactDivider divide( norm, max_sum );
    if ( ! divide.exact ) return false;

    static thread_local std::vector<OutPix> row_sums, accumulator;
    row_sums.resize( size_t(W) * size_t(H) );
    accumulator.assign( size_t(W), OutPix(0) );

    /* X pass: box sum of each row, the first and last xr pixels taking the
     * sum of the nearest complete window. */
    for (int y = 0; y < H; ++y) {
        const InPix* in = input.ptr(0, y);
        OutPix* sums = &row_sums[ size_t(y) * size_t(W) ];
        OutPix accum = 0;
        for (int x = 0; x < wx; ++x) accum += in[x];
        for (int x = 0; x <= xr; ++x) sums[x] = accum;
        for (int x = xr+1; x < W - xr; ++x) {
            accum += in[x + xr];
            accum -= in[x - xr - 1];
            sums[x] = accum;
        }
        for (int x = W - xr; x < W; ++x) sums[x] = accum;
    }

    /* Y pass over whole rows, dividing by the mask size on the way out. */
    OutPix* acc = accumulator.data();
    for (int y = 0; y < wy; ++y) {
        const OutPix* sums = &row_sums[ size_t(y) * size_t(W) ];
        for (int x = 0; x < W; ++x) acc[x] += sums[x];
    }
    auto write_row = [&]( int y ) {
        OutPix* out = output.ptr(0, y);
        for (int x = 0; x < W; ++x) out[x] = OutPix( divide( acc[x] ) );
    };
    for (int y = 0; y <= yr; ++y) write_row(y);
    for (int y = yr+1; y < H - yr; ++y) {
        const OutPix* add = &row_sums[ size_t(y + yr) * size_t(W) ];
        const OutPix* sub = &row_sums[ size_t(y - yr - 1) * size_t(W) ];
        for (int x = 0; x < W; ++x) {
            acc[x] += add[x];
            acc[x] -= sub[x];
        }
        write_row(y);
    }
    for (int y = H - yr; y < H; ++y) write_row(y);
    return true;
}

}

template <typename InPix, typename OutPix>
void smoothByAverage(
    const Image<InPix,2>& input,
    Image<OutPix,2>& output,
    int xr, int yr )
{
    if ( ! smoothByAverageRows( input, output, xr, yr ) )
        smoothByAverageReference( input, output, xr, yr );
}

template void smoothByAverage< StormPixel, SmoothedPixel >( const Image<StormPixel,2>&, Image<SmoothedPixel,2>&, int, int );

}
}
