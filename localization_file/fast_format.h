#ifndef DSTORM_LOCALIZATION_FILE_FAST_FORMAT_H
#define DSTORM_LOCALIZATION_FILE_FAST_FORMAT_H

namespace dStorm {
namespace localization_file {

/** Formats value exactly like std::ostream's default (printf "%.6g"): six
 *  significant digits, trailing zeros removed, exponent form outside
 *  [1e-5, 1e6). out must have room for 32 characters; the number of
 *  characters written is returned. Implemented with std::to_chars, which is
 *  several times faster than the stream formatting. */
int format_g6(double value, char* out);

/** Decimal integer into out (room for 32 characters); returns the length. */
int format_int(long long value, char* out);

}
}

#endif
