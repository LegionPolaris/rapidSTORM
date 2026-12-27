# rapidSTORM 3.3.2 on Apple Silicon: what was actually done (2026-12-24, updated 2026-12-25)

Result: native arm64 `rapidstorm` binary, built with Apple clang 17 against Homebrew
libraries, and a self-contained `rapidSTORM.app` that runs without Homebrew. Unit tests
pass (19 built-in cases + 4 standalone test programs), the GUI starts from Finder, and a
headless localisation job on a synthetic 30-frame TIFF finds 146 spots with a median
position error of 0.10 px against the simulated truth. The job gives byte-identical
output when run through the .app and through the plain build.

## Layout of this folder

- `rapidSTORM.app`         deployable bundle (38 MB), arm64, macOS 15.0 or later
- `rapidSTORM-3.3.2-macos-arm64.zip`  the same bundle zipped for transfer (13 MB)
- `make-app.sh`            builds the bundle from an installed prefix (see "App bundle")
- `rapidstorm/`            patched source tree (git branch `macos-arm64` on top of upstream master = 3.3.2)
- `rapidstorm-macos-arm64.patch`  the same patches as one diff (31 files, ~390 lines)
- `readsif-macos.patch`    the fix for the Andor SIF reader library
- `rapidstorm-arm64/`      bare relocatable build: `bin/rapidstorm`, `lib/libreadsif.1.dylib` (needs Homebrew)
- `e2e-sample/`            synthetic test stack, generator, accuracy checker, and the outputs
- `downloads/`             upstream tarballs (tinyxml 2.6.2, readsif 1.4.0)
- `logs/`                  brew/autoreconf/configure logs

The build itself was done in a space-free scratch directory because autotools/libtool
cannot cope with the space in "Application Support". Rebuild anywhere without spaces.

## Installing the app on another Mac (e.g. an M5 MacBook Pro)

Copy `rapidSTORM-3.3.2-macos-arm64.zip`, unzip, drag `rapidSTORM.app` to Applications.
The bundle is ad-hoc signed, not notarised, so Gatekeeper refuses it when it carries
the quarantine flag (anything downloaded or AirDropped). Either:

```bash
xattr -dr com.apple.quarantine /Applications/rapidSTORM.app
```

or open it once, then allow it under System Settings > Privacy & Security > "Open Anyway".
Requires macOS 15 or later on Apple Silicon (no Intel slice). Nothing else needs to be installed.

Command-line use: `rapidSTORM.app/Contents/MacOS/rapidstorm --help`. The CLI never reads
`dstorm-config.txt` (only the GUI does), so pass outputs explicitly:

```bash
rapidSTORM.app/Contents/MacOS/rapidstorm --InputFile stack.tif --PixelSizeInNM 100,100 --Basename out --ChooseTransmission Table --ChooseTransmission Image --ChooseTransmission Count --AutoTerminate --Run
```

## Dependencies used

Homebrew (all arm64): autoconf, automake, libtool, autoconf-archive, pkg-config,
boost 1.92, eigen@3 3.4.1, gsl 2.9, libtiff 4.7.2, graphicsmagick 1.3.50,
wxwidgets 3.4.0 (Cocoa), docbook (only for generating guilabels.h), ghostscript
(fonts for GraphicsMagick's image annotation at run time).

Built locally into a prefix: tinyxml 2.6.2 (static, `TIXML_USE_STL`, with a hand-written
`tinyxml.pc`) and readsif 1.4.0 (from the author's apt repo). Not used: libb64 (unused by
the code), protobuf (TSF output; Homebrew's needs C++17), DejaGnu integration tests.

## Source patches (rapidstorm-macos-arm64.patch)

1. configure.ac: `AC_ERROR` -> `AC_MSG_ERROR`; boost_system made optional (header-only since Boost 1.69, Homebrew ships no library); finds `xsltproc`, substitutes `XML_CATALOG_FILES` (defaults to doc/macos-catalog.xml when Homebrew's XML catalog exists) and generates `doc/version.ent` when the doc subdirectory is disabled.
2. Makefile.am: `-std=c++0x` -> `-std=gnu++14`; `-DBOOST_BIND_GLOBAL_PLACEHOLDERS -include boost/bind.hpp` (code uses global `_1`); `all-local: doxygen-doc` only when documentation is enabled; otherwise a rule builds `doc/guilabels.h` (a compile input of simparm/GUILabelTable.cpp) as a BUILT_SOURCE.
3. stack_realign.h: `force_align_arg_pointer` only on x86.
4. helpers/make_unique.hpp: use `std::make_unique` on C++14.
5. simparm/Entry.hpp: `add_attributes(const Eigen::MatrixBase<Derived>&)` (Eigen 3.4 protects the copy ctor).
6. boost/units/Eigen/Array: version guard used `EIGEN_MINOR_VERSION` (patch level); now `EIGEN_VERSION_AT_LEAST(3,2,0)`. Fixes ambiguous `floor`/`round`.
7. input_simulation/Fluorophore.cpp: cast dimensionless quantities to int before indexing (Eigen 3.4 IndexedView).
8. outputs/DriftRemover.cpp: `operator<` made const (libc++ algorithms).
9. simparm/wx_ui/image_window/ZoomSlider.cpp: one-argument `SetTickFreq` on wx >= 3.0 (the two-argument form is the deprecated 2.8 API); the 2.8 call is kept behind `wxCHECK_VERSION`.
10. helpers/back_inserter.h: rewritten without iterator_facade, with std iterator typedefs (libc++ `iterator_traits` rejects Boost traversal tags).
11. engine/SpotFitter.h: `any_iterator<..., std::output_iterator_tag>` instead of a Boost traversal tag.
12. image/instantiate.cpp: explicitly instantiate `deep_copy` and `fill` (clang does not get them implicitly).
13. simparm/text_stream/unit_tests.cpp: suite renamed; Boost.Test now rejects the duplicate name "gaussian_psf".
14. doc/macos-catalog.xml: XML catalog mapping the OASIS entity URL to Homebrew's DocBook files so `guilabels.h` can be generated offline. Paths are hard-coded to /opt/homebrew.
15. config_file.cpp: `RAPIDSTORM_DATA_DIR` environment variable overrides the compiled-in data directory. The .app launcher sets it so the GUI finds `dstorm-config.txt` inside the bundle.
16. simparm/wx_ui/Sizer.cpp: `SetCols(3)` before `AddGrowableCol(1)`. A wxGridBagSizer starts with one column and wxWidgets silently refuses to mark column 1 growable, so every job-options page collapsed to an 80 px strip with the controls off-screen (same code in wx 3.0.5, so this was presumably always broken on wx 3). Verified with a screenshot of the bundled app: fields, pop-ups and buttons fill the window.
17. expression/Source.cpp: the expression filter tested its null-able expression slots with `&*i != NULL`, which dereferences the null pointer before comparing it. clang at -O2 treats that as proof the pointer is non-null, drops the test, and calls `announce()` on null: every job whose output chain contains an Expression filter (the default GUI configuration does) crashed at start with SIGSEGV, reported through GraphicsMagick's signal handler as an abort. Index-based loops with `is_null(n)` now.
18. ui/serialization/serialize.cpp: writing a job-options file (the `-settings.txt` written at job start, and Job > Save...) silently did nothing when the file could not be opened. It now throws, which the job starter reports as "Starting job failed: Unable to open ... for writing".
19. simparm/wx_ui/RootNode.cpp: Job > Save... shows that error in a dialog instead of swallowing it.
20. simparm/wx_ui/ScrolledTabNode.cpp, ScrolledWindowNode.h: Job > Save... cast the selected notebook page to the job-options window unconditionally. With a running job's tab selected that threw std::bad_cast inside the wx event handler, so nothing was written and nothing was said. It now looks for the options window below the page and explains itself when the selected tab is a running job. Verified in the GUI: Save on the Job options tab writes the file (215 lines), Save on a job tab shows the message.

21. GUIThread.cpp/.h: after the GUI had exited, the task loop called `wxEntry()` a second time
    whenever a job thread posted another widget update. On Cocoa the second `[NSApplication run]`
    never gets `applicationDidFinishLaunching`, so it never returned: Cmd+Q closed the window and
    left a windowless process behind. wxEntry now runs once per process; later tasks are dropped
    and the loop just waits for the job threads.
22. simparm/wx_ui/App.cpp/.h: Quit (Cmd+Q, the application menu) is handled by the app
    (`wxID_EXIT` and `OSXOnShouldTerminate`): running jobs are stopped first, then every
    top-level window is closed once the last job has gone. Closing the windows while a job
    still posts updates crashed in `CheckBox::show_program_value`. `OnExit` stops the jobs too,
    for any other way the main loop ends. The display name is "rapidSTORM" (the menu said
    "Quit Rapidstorm-bin").
23. simparm/wx_ui/RootNode.cpp: the main window's red close button quits the same way. The
    initial 800x1000 window is clamped to the display's usable area (`wxGetClientDisplayRect`),
    so the Run button at the bottom is on screen on a MacBook display at the default scaling
    (982 pt high); before, the window ran off the bottom unless it was made full-screen. The
    frame is also tracked through a shared slot that is nulled in its destructor, so nothing
    touches it after the quit.
24. outputs/ProgressMeter.cpp: the progress entry is set determinate when the job stores its
    results. `wxGauge::Pulse()` on Cocoa switches the NSProgressIndicator to indeterminate and it
    keeps animating until a value is set, which is why the bar oscillated forever after the job
    had finished.
25. simparm/wx_ui/image_window/Key.cpp, ScaleBar.cpp, TextfieldNode.cpp: the colour key labels and
    the scale bar are drawn in the system text colour (they were black on the dark background in
    dark mode); the key is redrawn whole on every update (changed entries left old labels showing
    through); the "uncommitted value" field colour has a dark-mode variant.
26. simparm/wx_ui/ScrolledWindowNode.cpp/.h, WindowNode.h: the option widgets of a job tab go into
    one content panel inside the wxScrolledWindow instead of being its direct children, so
    scrolling moves one native view instead of a few hundred. Scrolling the Expert-level tab is
    smooth now; a 6-second profile while scrolling showed the main thread 86% idle.

Also needed, not in the patch: current `config.guess`/`config.sub` (autoreconf provides them),
`m4/wxwin.m4` from wxWidgets 3.4.0 (Homebrew does not install it), and a `README` symlink to
README.md (automake insists). The guilabels.h rule assumes an in-tree build.

readsif: `read_sif.h` gets `typedef off_t off64_t;` and `read_sif.c` maps `ftello64`/`fseeko64`
to `ftello`/`fseeko` on Apple and FreeBSD (off_t is already 64-bit there).

## Reproduce

```bash
brew install autoconf automake libtool autoconf-archive pkg-config boost eigen@3 gsl libtiff graphicsmagick wxwidgets docbook ghostscript
export P=$HOME/rs-deps                                   # no spaces in any path
export PKG_CONFIG_PATH=/opt/homebrew/lib/pkgconfig:/opt/homebrew/opt/eigen@3/share/pkgconfig:$P/lib/pkgconfig
export CPPFLAGS="-I/opt/homebrew/include -I$P/include -DNDEBUG" LDFLAGS="-L/opt/homebrew/lib -L$P/lib"
export CXXFLAGS="-O2 -g0" CFLAGS="-O2 -g0" ACLOCAL_PATH=/opt/homebrew/share/aclocal LIBTOOLIZE=glibtoolize
# tinyxml: compile the 4 .cpp with -DTIXML_USE_STL into $P/lib/libtinyxml.a, prepend the define to tinyxml.h, write tinyxml.pc
# readsif: apply readsif-macos.patch, copy new config.guess/config.sub, ./configure --prefix=$P --disable-static && make install
cd rapidstorm && ln -sf README.md README && autoreconf -fi      # needs m4/wxwin.m4 in place
./configure --prefix=$HOME/rapidstorm-arm64 --enable-specialized-fitters --disable-override-check --disable-documentation
make -j10 && make check && make install
./make-app.sh $HOME/rapidstorm-arm64 $HOME/Desktop Microscope.ico   # -> $HOME/Desktop/rapidSTORM.app
```

## App bundle (make-app.sh)

`Contents/MacOS/rapidstorm` is a 15-line sh launcher that sets `MAGICK_CONFIGURE_PATH`,
`MAGICK_CODER_MODULE_PATH` and `RAPIDSTORM_DATA_DIR` to the bundle's Resources and
`exec`s `rapidstorm-bin`. `Contents/Frameworks` holds the 32 non-system dylibs the binary
and the GraphicsMagick coder modules link against (wxWidgets, Boost, GSL, GraphicsMagick,
libtiff, libpng, libjpeg, webp, freetype, lcms2, ltdl, zstd, lzma, brotli, pcre2, readsif),
all rewritten to `@rpath` and ad-hoc signed. `Contents/Resources` holds the default config,
GraphicsMagick's config files, 13 coder modules (png jpeg tiff bmp gif pnm miff xc txt null
gray rgb) and the 95 Ghostscript Type 1 fonts GraphicsMagick annotates with.

Two things the script works around:

- GraphicsMagick's `type-ghostscript.mgk` names fonts by absolute path. The bundle ships it
  as a template and the launcher writes a filled-in copy to `$TMPDIR/rapidstorm-gm-config-<uid>`
  on every start.
- libltdl opens an installed module through the `libdir` recorded in its `.la` file first.
  On a Mac with Homebrew that loaded Homebrew's coder and a second libGraphicsMagick, which
  aborted with `LockSemaphoreInfo` assertion on the first PNG write. The bundled `.la` files are
  marked `installed=no` so ltdl loads the `.so` beside them.

Verified: launched via `open -a`, Job > Localization > Default shows the output tree from the bundled `dstorm-config.txt`; `lsof` showed 31 libraries loaded from the bundle and none from
/opt/homebrew; `DYLD_PRINT_LIBRARIES` during a headless job showed the same; the job's `out.png`
and `out.txt` are byte-identical to the plain build's; `codesign --verify --deep --strict` passes
before and after the zip round trip. `spctl --assess` rejects it, as expected for an ad-hoc signature.

The zips are made with `ditto -c -k --keepParent --norsrc --noextattr --noacl --noqtn`. A plain
`ditto -c -k` stores AppleDouble (`._*`) entries, and `unzip` in Terminal extracts those as real
files inside the bundle, which breaks the seal ("a sealed resource is missing or invalid");
Finder's Archive Utility was fine with it. Without them both `unzip` and `ditto -x -k` give a
bundle that passes `codesign --verify --deep --strict`.

## Known limitations / next steps

- The GUI's Help menu expects `manual.zip` and `alias.h` from the documentation build, which is
  off; the help entries do nothing.
- Andor SIF input is compiled in but untested (no .sif sample).
- TSF (protobuf) output is off. Enable by building protobuf 3.21.x and fixing `<endian.h>` in tsf/Output.cpp.
- Ad-hoc signature only. Notarising needs a Developer ID certificate.
- Only the listed GraphicsMagick coders are bundled; other output formats will fail to write.
- Results on arm64 may differ in the last digits from x86 builds (fused multiply-add). Use `-ffp-contract=off` for a strict comparison.
- "Minimum spot distance" is one field here and two on the Windows build because the builds are
  different versions, not because of the port: upstream commit ff75bc51 (2014-05-18, after the
  3.3.1 release) replaced the 2D non-maximum suppression (`NonMaximumSuppression`, a pixel vector,
  3 x 3 px) by a distance-based one (`FitPositionEpsilon`, one length, 500 nm). The same change,
  plus about 130 later engine commits (background subtraction before spot finding, round-robin
  plane candidate search, a fit-position deduplicater), is the most likely reason the number of
  localisations differs from a Windows 3.3.0/3.3.1 run of the same images. Floating-point
  differences (arm64 fused multiply-add, 32-bit x87 on old Windows builds) can flip borderline
  spots too, but not by much. To compare like with like, build the tree at the 3.3.1 tag
  (commit 633a8a51) with these patches, or run the Windows build with the same settings file.
- The window-size clamp was verified by geometry only: this Mac's screen is taller than the
  window, so the clamp does not trigger here.
- Review suggestions not applied: the global `-include boost/bind.hpp`, the `input_iterator_tag`
  lie in back_inserter.h, its `namespace boost`, and the hard-coded Homebrew paths in doc/macos-catalog.xml.

27. Regression test on real data: sample/lamin-b1 in the handoff runs the
    100,000-frame Lamin B1 acquisition (two 50,000-frame MicroManager files
    joined in time) and compares the localisations file byte-for-byte with
    the reference summary. Output file names in a --config file are taken
    literally, so the template carries full @BASENAME@ paths.

28. simparm/wx_ui/ScrolledTabNode.cpp, ScrolledWindowNode.cpp/.h, CheckboxNode.cpp: closing a
    job's tab and then its result image window aborted. The tab's close button deleted the
    page's whole widget tree (wxAuiNotebook uses `delete`, so the ScrolledWindow::Destroy
    override that stops the job and releases its config never ran), while the job stayed
    alive on the image window's termination block; closing that window then cleared the
    job's "show output" setting and posted a GUI task to its checkbox, which had been freed.
    The notebook now vetoes the page-close event, parks the page hidden, and runs
    ScrolledWindow::close() (stop the job, release the config); the page is destroyed when
    the job's node removes it. CheckBox additionally nulls its node's pointer on destruction,
    so a late show_program_value() is a no-op. Verified in the GUI: run, close tab, close
    image window; and run, close image window, close tab; then quit, no report in
    DiagnosticReports.
