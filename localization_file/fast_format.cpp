/* This file is compiled as C++17 (see Makefile.am) because std::to_chars for
 * floating point numbers is not available in the C++14 mode used by the rest
 * of the code base. */
#include "localization_file/fast_format.h"

#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstring>

namespace dStorm {
namespace localization_file {

/* macOS's printf (and therefore std::ostream, which the localization file was
 * written with) differs from the C standard in one case: when the value is an
 * exact round-half-even tie at six significant digits, for example 2912005,
 * the trailing zeros of the mantissa are kept ("2.91200e+06" instead of
 * "2.912e+06"). Such ties are integers whose significant digits end in 5 with
 * exactly seven of them; those values are handed to snprintf so that the file
 * stays byte-identical to the stream output. */
static bool is_exact_tie(double value)
{
    double magnitude = std::fabs(value);
    if (magnitude < 1e6 || magnitude >= 1e15 || magnitude != std::floor(magnitude))
        return false;
    long long n = static_cast<long long>(magnitude);
    while (n % 10 == 0) n /= 10;
    return (n % 10 == 5) && n >= 1000000 && n < 10000000;
}

int format_g6(double value, char* out)
{
    if (is_exact_tie(value)) {
        return std::snprintf(out, 32, "%.6g", value);
    }
    std::to_chars_result r = std::to_chars(out, out + 32, value, std::chars_format::general, 6);
    if (r.ec != std::errc()) {
        return std::snprintf(out, 32, "%.6g", value);
    }
    return static_cast<int>(r.ptr - out);
}

int format_int(long long value, char* out)
{
    std::to_chars_result r = std::to_chars(out, out + 32, value);
    return static_cast<int>(r.ptr - out);
}

}
}
