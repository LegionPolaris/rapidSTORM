/* rapidstorm-stack: read frames of an image stack with libtiff, for the
 * SwiftUI front end (ImageIO cannot decode the OME-TIFF stacks cameras
 * write). Built and bundled by make-app.sh next to rapidstorm-bin.
 *
 *   rapidstorm-stack info  STACK.tif          frames, width, height, bits
 *   rapidstorm-stack frame STACK.tif N        frame N (0-based) as raw 16-bit
 *                                             little-endian pixels on stdout
 *   rapidstorm-stack mip   STACK.tif OUT.tif  maximum-intensity projection
 *                                             over all frames, 16-bit TIFF
 *                                             stretched to 0..65535 as the
 *                                             engine's own projection is;
 *                                             prints "progress i N" lines
 *
 * Frames are read in file order with TIFFReadDirectory, which is linear in
 * the number of frames; TIFFSetDirectory would walk the IFD chain again for
 * every frame.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <tiffio.h>

static void quiet(const char *m, const char *f, va_list a) { (void)m; (void)f; (void)a; }

static int frame_shape(TIFF *t, uint32_t *w, uint32_t *h, uint16_t *bits, uint16_t *spp) {
    *bits = 8; *spp = 1;
    if (!TIFFGetField(t, TIFFTAG_IMAGEWIDTH, w) || !TIFFGetField(t, TIFFTAG_IMAGELENGTH, h)) return 0;
    TIFFGetField(t, TIFFTAG_BITSPERSAMPLE, bits);
    TIFFGetField(t, TIFFTAG_SAMPLESPERPIXEL, spp);
    return *bits == 8 || *bits == 16;
}

/* Reads the current directory into out (w*h 16-bit values, first sample of each pixel). */
static int read_frame(TIFF *t, uint16_t *out, uint32_t w, uint32_t h, uint16_t bits, uint16_t spp) {
    tmsize_t size = TIFFScanlineSize(t);
    unsigned char *row = malloc(size);
    if (!row) return 0;
    for (uint32_t y = 0; y < h; y++) {
        if (TIFFReadScanline(t, row, y, 0) < 0) { free(row); return 0; }
        uint16_t *dst = out + (size_t)y * w;
        if (bits == 16) {
            const uint16_t *src = (const uint16_t *)row;
            for (uint32_t x = 0; x < w; x++) dst[x] = src[x * spp];
        } else {
            for (uint32_t x = 0; x < w; x++) dst[x] = row[x * spp];
        }
    }
    free(row);
    return 1;
}

static int count_frames(TIFF *t) {
    int n = 1;
    while (TIFFReadDirectory(t)) n++;
    return n;
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: rapidstorm-stack info|frame|mip STACK [N|OUT]\n"); return 2; }
    TIFFSetWarningHandler(quiet);
    TIFFSetErrorHandler(quiet);
    const char *cmd = argv[1], *path = argv[2];
    TIFF *t = TIFFOpen(path, "r");
    if (!t) { fprintf(stderr, "cannot open %s\n", path); return 1; }
    uint32_t w, h; uint16_t bits, spp;
    if (!frame_shape(t, &w, &h, &bits, &spp)) { fprintf(stderr, "unsupported image (only 8- and 16-bit)\n"); return 1; }

    if (strcmp(cmd, "info") == 0) {
        int n = count_frames(t);
        printf("frames %d\nwidth %u\nheight %u\nbits %u\n", n, w, h, bits);
    } else if (strcmp(cmd, "frame") == 0) {
        if (argc < 4) return 2;
        long n = atol(argv[3]);
        if (n < 0 || !TIFFSetDirectory(t, (tdir_t)n)) { fprintf(stderr, "no frame %ld\n", n); return 1; }
        if (!frame_shape(t, &w, &h, &bits, &spp)) return 1;
        uint16_t *px = malloc((size_t)w * h * 2);
        if (!px || !read_frame(t, px, w, h, bits, spp)) { fprintf(stderr, "cannot read frame %ld\n", n); return 1; }
        fwrite(px, 2, (size_t)w * h, stdout);
        free(px);
    } else if (strcmp(cmd, "mip") == 0) {
        if (argc < 4) return 2;
        int total = count_frames(t);
        TIFFSetDirectory(t, 0);
        uint16_t *px = malloc((size_t)w * h * 2), *mip = calloc((size_t)w * h, 2);
        if (!px || !mip) return 1;
        int i = 0;
        do {
            uint32_t fw, fh; uint16_t fb, fs;
            if (!frame_shape(t, &fw, &fh, &fb, &fs) || fw != w || fh != h) break;
            if (!read_frame(t, px, w, h, fb, fs)) break;
            for (size_t k = 0; k < (size_t)w * h; k++) if (px[k] > mip[k]) mip[k] = px[k];
            i++;
            if (i % 500 == 0 || i == total) { printf("progress %d %d\n", i, total); fflush(stdout); }
        } while (TIFFReadDirectory(t));
        /* The engine's MaximumImage output is stretched over the full range;
         * do the same so the two look alike and open bright in any viewer. */
        uint16_t lo = 65535, hi = 0;
        for (size_t k = 0; k < (size_t)w * h; k++) { if (mip[k] < lo) lo = mip[k]; if (mip[k] > hi) hi = mip[k]; }
        if (hi > lo) for (size_t k = 0; k < (size_t)w * h; k++) mip[k] = (uint16_t)(((uint32_t)(mip[k] - lo) * 65535u) / (hi - lo));
        TIFF *o = TIFFOpen(argv[3], "w");
        if (!o) { fprintf(stderr, "cannot write %s\n", argv[3]); return 1; }
        TIFFSetField(o, TIFFTAG_IMAGEWIDTH, w);
        TIFFSetField(o, TIFFTAG_IMAGELENGTH, h);
        TIFFSetField(o, TIFFTAG_BITSPERSAMPLE, 16);
        TIFFSetField(o, TIFFTAG_SAMPLESPERPIXEL, 1);
        TIFFSetField(o, TIFFTAG_PHOTOMETRIC, PHOTOMETRIC_MINISBLACK);
        TIFFSetField(o, TIFFTAG_PLANARCONFIG, PLANARCONFIG_CONTIG);
        TIFFSetField(o, TIFFTAG_COMPRESSION, COMPRESSION_LZW);
        TIFFSetField(o, TIFFTAG_ROWSPERSTRIP, h);
        TIFFSetField(o, TIFFTAG_SOFTWARE, "rapidSTORM for macOS (maximum-intensity projection)");
        for (uint32_t y = 0; y < h; y++) TIFFWriteScanline(o, mip + (size_t)y * w, y, 0);
        TIFFClose(o);
        printf("done %d %d\n", i, total);
        free(px); free(mip);
    } else { fprintf(stderr, "unknown command %s\n", cmd); return 2; }
    TIFFClose(t);
    return 0;
}
