# Benchmarks (M4)

How fast the macOS engine localises, how to measure it yourself, and what
the M4 pass changed.

## The harness

`macos/bench/rapidstorm-bench` runs one headless localization job through
the same simparm protocol the apps use (via `rapidstorm-batch`) and records
the engine's own job time (from *Run* to *Progress 1*), process wall time,
CPU time, peak memory and the number of localizations written:

    macos/bench/rapidstorm-bench --repeat 3 --label "my build" \
        --json bench.jsonl lamin-settings.txt lamin.ome.tif

* `--frames N` limits every channel to its first N frames (quick runs).
* `--cpus N` overrides the saved thread count; without it the saved value is
  kept so builds compare like with like.
* `--engine` names the launcher (`rapidSTORM.app/Contents/MacOS/rapidstorm`
  of the classic app, or `…/Contents/Helpers/rapidSTORM Engine.app/Contents/MacOS/rapidstorm`
  in the SwiftUI app); default `$RAPIDSTORM_ENGINE`.
* `--json` appends one line per run; the table at the bottom of this file is
  built from those.

`macos/bench/profile.sh BENCH-SETTINGS.txt STACK.tif [SECONDS] [OUTDIR]`
starts the same job and samples the engine with `sample`, printing the
heaviest leaf frames (`WAIT=3` shortens the start-up wait for short jobs).

## Workload

The testers' Lamin B1 stack: 50,000 frames of 128×128 16-bit pixels
(1.8 GB OME-TIFF), with the settings file saved beside it. Those settings
have two input channels, the stack and a second file beside it, joined one
after the other, so each run decodes 100,000 frames and fits about 1.76
million spots. Machine: Apple M4 Pro (10 performance + 4
efficiency cores), 24 GB, macOS 27.3. Engine 0.2.0.2 build 1406, Homebrew
Boost 1.92 / Eigen 3.4 / GSL 2.9 / libtiff 4.7.

## Where the time goes

Sampling a full run (6 s of a 10 s job, 10 worker threads):

* The worker threads spend under 1 % of their samples waiting on locks or
  reading the file: the TIFF decode and the per-frame fit stay in the
  workers, and the result queue to the output thread never fills. The
  engine is compute-bound and scales with threads.
* Of the compute, roughly two thirds is the Gaussian fit (`nonlinfit`
  evaluation, Eigen matrix products, LDLT solves, `gaussian_psf`), the rest
  the spot finder (`CandidateTree::fill`, `smoothByAverage`), the fit-window
  cutter and allocation.
* The other threads (GUI thread, simparm image window, output) are idle
  most of the time.

## Numbers

Median engine job time over 3 runs, full stack, 1,763,928 localizations in
every run (the outputs are identical across builds and thread counts).

| build | threads | job time | localizations/s |
|---|---|---|---|
| baseline, `-O2` | 10 (saved in the settings) | 10.2 s | 173 k |
| baseline, `-O2` | 12 | 10.0 s | 176 k |
| baseline, `-O2` | 14 (all cores) | 9.2 s | 192 k |
| `-O3` | 10 | 11.0 s | 160 k |
| `-O2 -flto=thin -fno-math-errno` | 10 | 10.2 s | 174 k |
| baseline, `-O2`, first channel only (50,000 frames) | 10 | 6.1 s | 144 k (881,964 spots) |

For scale: the first 5,000 frames (178,474 localizations) take about 2.5 s.

## Cost of the extra outputs (testers' round 3)

The testers asked what the optional outputs cost, with localisation the
priority. Same harness, same stack (both channels, 100,000 frames,
1,763,928 localizations), the 0.5.0.2 engine on all 14 cores, median of 3:

| settings | job time | localizations/s |
|---|---|---|
| testers' chain (Count, Progress, Cache > Expression > Image + Table) | 10.0 s | 176 k |
| the same plus the maximum-intensity projection output | 11.2 s | 157 k |

So the engine's projection output costs about 1 s on this stack (+11 %),
because it runs inside the engine's output chain, frame by frame, while the
localisation runs. The SwiftUI app therefore offers the projection two ways:

* ticked before the run, the engine writes it as above;
* *Build Projection from the Stack* afterwards reads the stack again with
  the bundled `rapidstorm-stack` helper (libtiff): 50,000 frames of
  128×128 in about 1.5 s, in a separate process, so the localisation is
  not touched at all.

The Count and Progress outputs could not be timed separately: the harness
(and the app) learn that a job has finished from the Progress value
reaching 1, so a settings set without it never reports completion. Both
outputs only increment a counter per frame; nothing in the profile above
attributes measurable time to them.

## What changed in M4

* **Thread count.** The engine defaults `CPUNumber` to the number of online
  cores, but a settings file carries the count of the machine it was saved
  on (the testers' file says 10). The SwiftUI app and `rapidstorm-batch`
  now drop that line when loading settings, so a job uses every core of the
  machine it runs on; `rapidstorm-batch -c N` and the Expert option
  *Number of CPUs to use* still pin it.
* **Compiler flags.** `-O3` and thin LTO measured the same as `-O2` within
  noise (the hot code is header-only Eigen and `nonlinfit` templates, already
  inlined, and clang targets `apple-m1` by default), so the build keeps
  `-O2 -g0 -DNDEBUG`.
* **The settings join two stacks.** The testers' settings file has two
  input channels: the stack and a second file beside it named as a copy.
  The engine appends the second channel's frames after the first (frame
  numbers 50,000–99,997 in the table), so the job decodes and fits 100,000
  frames and writes 1,763,928 localizations; the first channel alone takes
  6.1 s for 881,964. The fits of the two halves differ slightly, so the files
  are not byte-identical copies; whether both belong in one job is for the
  person who saved the settings to decide (Input options ▸ Number of input
  channels). The SwiftUI app now warns before *Run* when two channels name
  the same file.

## Performance round 4 (2026-12-29): engine changes with identical output

Reference run: the testers' settings on the Lamin B1 stack (two channels,
100,000 frames, 1,763,928 localizations), all 14 cores, warm file cache,
baseline engine 0.5.0.3. Every step is checked by `cmp` of the 106 MB
localization table against a baseline run: *byte-identical* below means the
same localizations with the same digits. The rendered PNG is not a usable
check: two runs of the unchanged baseline already differ (mean absolute
pixel difference 9 on the 16-bit scale) because the image's intensity
scaling is sampled at the periodic display refresh; the images of the
steps below differ from the baselines by less than that.

| step | job time, 3 runs | localization table |
|---|---|---|
| baseline 0.5.0.3 | 10.0 s (10.02, 10.04, 10.18) | reference; two runs byte-identical |
| A. fixed-size fit algebra, reusable fit functions | 9.1 s (9.08, 9.17; 10.12 with cold cache) | byte-identical |
| D. localization table written with `std::to_chars` in 64 KiB blocks | 9.1 s (9.01, 9.13, 9.22) | byte-identical |
| B. fit-window cutter without per-spot allocation, quantile over raw pixels | 9.1 s (9.13, 9.09, 9.14, 9.18, 9.19; two runs at 8.0) | byte-identical |
| C. row-oriented box filter in the spot finder | 9.1 s (9.20, 9.20, 9.04, 9.04; three earlier runs 8.12, 8.05, 9.13) | byte-identical |
| **all four together vs baseline, interleaved** | **10.1 s → 9.1 s** (baseline 10.12, 10.11, 11.11, 11.22) | byte-identical |

### A. Fit algebra without heap allocation, fixed sizes for two-kernel fits

* `nonlinfit::Evaluation` (gradient, Hessian, positions) now carries a
  compile-time bound of 32 variables, so Eigen keeps the storage inline:
  no allocation per fit or per evaluation, and no blocked general kernels
  for the dynamically sized Levenberg-Marquardt state. A function with more
  variables is rejected with a clear error instead of growing on the heap.
* `Distance` is instantiated with fixed sizes for 3 to 10 term variables
  (two-kernel 2D fits have 7, which previously fell back to dynamic sizes).
* The per-plane fit functions (terms and the window's data copy) are kept per
  window width and metric and refilled for each spot instead of being
  allocated and freed for every spot.
* Profile after A (4 s sample, 14 workers at 100 %): the fits' own arithmetic
  dominates; what remains of Eigen's blocked kernels (about 12 % of worker
  time) are products whose inner dimension is the window width (14) or the
  joint chunk size (8), which Eigen sends to its blocked code even at fixed
  sizes; the pivoted 7×7 LDLT solve takes about 8 %.

### D. Localization file writer

* Each value was formatted with `ostream << double`, which took 70 % of the
  output thread's busy time (37 % busy during the run after A, and it would
  have become the limit once the workers get faster). The fields are now
  formatted with `std::to_chars` into a line buffer that is handed to the
  stream in 64 KiB blocks; the output thread is 11 % busy. The job time does
  not change because the workers are still the limit.
* The digits are the same: `to_chars` with six significant digits matches
  the stream's `%g` output, checked on 14.5 million values, except for one
  macOS libc quirk: an exact round-half-even tie such as 2912005 is printed
  by the system printf as `2.91200e+06`, with its trailing zeros. Such ties
  are integers with exactly seven significant digits ending in 5; the writer
  recognises them and formats them through `snprintf`, so the file stays
  byte-identical to the old one. (This data set has no such value.)
* `std::to_chars` for floating point needs C++17; the formatting function
  is compiled as its own small library with `-std=gnu++17` while the rest of
  the engine stays at C++14.

### B. Fit-window cutter

* The cutter keeps its plane stack, the region-of-interest list and the
  pixel list between spots instead of allocating them for every spot and
  plane, and the scaled projection maps pixels to sample space through two
  per-axis tables computed once (the mapping is separable, and the tables
  hold exactly the values the per-pixel multiplication produced).
* The 25 % background quantile is taken over the raw 16-bit pixels and
  converted to photons afterwards: the conversion is monotonic for a positive
  photon response, so the k-th smallest converted value is the converted
  k-th smallest pixel. (A non-positive photon response falls back to the
  old float path.)
* Interleaved runs against the step-D engine show no measurable change in
  job time (medians 9.13 s and 9.18 s; the cutter was about 2.5 % of worker
  time and the fit arithmetic dominates). Kept for the smaller allocation
  rate; the table is byte-identical.

### C. Spot finder

* The Average smoother's box filter runs row by row: the X pass writes each
  row's sliding sum into a buffer, the Y pass adds and subtracts whole rows
  into one accumulator row, and the division by the mask size is folded into
  the final write as one 64-bit multiply and shift (exact for every sum the
  filter can produce; the proof is in the source, and a test checked every
  value for masks up to 21×21). The old column-wise pass strode through
  memory one pixel per row and divided every pixel separately. Same integer
  sums, same quotients, so the smoothed image and the candidates are the
  same; the smoother's share of worker time fell from 2.3 % to 0.9 %.
* The candidate list (non-maximum suppression and the sorted top-N list,
  2.6 % of worker time) was left as it is: its results depend on the exact
  scan order of equal maxima and on the interplay of merging with the dynamic
  rejection threshold, and no faster structure reproduces those identically.
  The fallback (reference) implementation of the smoother is kept for images
  smaller than the mask and for strided images.

### What is left

After the four steps the workers spend their time in the fit itself: the
model evaluation (`Distance::evaluate_chunk` and the Gaussian terms, about
a third of worker time), the 7×7 Levenberg-Marquardt solve and Eigen's
small products. Making those faster means changing the order of floating
point operations (coefficient-wise products, fused multiply-add, a different
exp), which changes localizations in the last digits: an experiment with
Eigen's coefficient-wise products was byte-identical but not faster, so it
was not kept. Anything beyond this trades identical output for speed and
needs a decision on an acceptable tolerance.

## Not changed (and why)

* **Eigen on Accelerate.** The fit solves 14×4 and 8×2 systems; BLAS calls
  would cost more than they save at that size.
* **Candidate list of the spot finder** (2.6 % of worker time): see round
  4, step C. The allocation per spot and the box filter were changed in
  round 4 (steps A to C).
