# rapidSTORM for macOS — Tier 3 prototype: a SwiftUI front end

This is a new, native macOS front end for rapidSTORM 3.3.2. It contains no
wxWidgets: the engine (the unchanged macOS build of `rapidstorm`) runs as a
child process and the front end talks to it over rapidSTORM's own *simparm
text protocol*, the same stream the original Java GUI used. The engine, its
fitting code and its outputs are untouched, so results are identical (the
sample stack gives 146 localisations in both front ends).

## How it fits together

```
rapidSTORM.app                         (SwiftUI, ~2,000 lines of Swift)
└── Contents/Helpers/rapidSTORM Engine.app   (the wx build, used headless)
        rapidstorm --config dstorm-config.txt --SimparmControl
                 ▲ stdin: commands            │ stdout: declarations
                 │                            ▼
   EngineProcess  ──lines──►  ProtocolParser  ──►  SimparmNode tree
                                                     │ (@Observable)
   SwiftUI views render the tree:  Set/Object → sections and disclosure groups,
   IntegerEntry/FloatEntry/StringEntry → text fields (with units, matrices,
   optional check box), BoolEntry → switch, ChoiceEntry → pop-up plus the
   chosen option's own entries, FileEntry → field + Choose…, TriggerEntry →
   button, ProgressEntry → progress bar.
```

The protocol, as the engine speaks it (see `ProtocolParser.swift`):

* `attach` → the engine dumps its whole option tree as nested
  `declare <Type>` … `name <n>` … `<attr> set <v>` … `end` blocks.
* Later changes arrive as `in A in B in <attr> set <v>`, `… unset`,
  `in A in B declare <Type>` … `end`, and `in A in B remove <n>`.
* The front end sends `in A in B in value set <v>` to change an entry and
  `in Car in Run in value set 1` to press Run. A job then appears as a new
  top-level `dStormJob01` set with its own progress, count and output
  settings, which the front end shows as a job page.
* Dialogs arrive as `declare simparmMessage` blocks and are shown as alerts.
* The engine echoes every change, so what you see is always the engine's
  own state, never a local guess.

Result images: the text-mode engine has no image window, so the front end
asks the job's image output to store its current picture (`SaveImage`) once
a second while the job runs and shows the PNG it writes; after the job
finishes it shows the final image. The image view zooms (pinch, ⌘-scroll,
the −/+/Fit/1:1 buttons, double-click toggles fit and 1:1) and pans (drag
or scroll), with pixels kept sharp when magnified. "Open in Preview"
opens the file.

Live plot: the job page also plots localizations per frame while the job
runs, read from the localizations file the "Localizations file" output
writes (`Engine/LocalizationStream.swift` follows the file and counts the
frame-number column). The engine writes that file in blocks, so the plot
trails the count by a block; on the 100,000-frame sample it fills in over
the ten seconds the job takes. A job without that output has no plot.

## What works in this prototype

* All three option groups (Input, Engine, Output) and the General entries,
  on one page, at all three user levels (menu **User Level**), with units, two-field
  values, optional values, pop-ups that reveal the chosen option's settings,
  tabs, nested groups and the output tree (add/remove output modules).
* Choose… buttons use the native open/save panels. Files can also be
  dropped on the window: a settings file is loaded as the job options, an
  image stack (.tif/.tiff/.sif/.stk) becomes the input file of the first
  channel. The same happens for files opened with the app from the
  Finder or the Dock.
* Job ▸ Close Job (Control-C) closes the job whose tab is selected or
  whose window is in front; a running job is stopped first.
  Closing a job also closes its own window if it had one.
* Run (⌘R, or the button in the bottom bar): the job page shows count,
  state, time taken (wall time from the job's start until its progress
  reaches 100 %), progress, the live per-frame plot and the result image;
  Stop Computation / Close Job.
* Changing the X, Y or Z resolution under "Select dimensions to bin" on
  a finished job starts a **new job**: the finished job's own settings
  (the `-settings.txt` it wrote, else the current options) with the new
  resolution, writing under the basename with a tag such as `-x20nm`
  appended so nothing of the first job is overwritten and the two can be
  compared side by side. The finished job also re-bins its own picture
  from the cached localizations, as the wx front end does. Other display
  settings (colour scheme, intensity, …) only re-bin: the job page shows
  "Rebuilding image…" until the engine has rewritten the result file and
  the view reloads it.
* Jobs side by side: *Open in New Window* on a job tab (or the tab's
  context menu) opens that job in its own window; Job ▸
  Compare Jobs Side by Side (⇧⌘J, also in the Window menu) opens every
  job in a window and tiles them across the screen. Each window has the
  same stats, plot, image and settings as the job page, and its own
  Stop/Close button.
* File ▸ New Localization Job (⌘N) resets to defaults; File ▸ Save
  Settings… (⌘S) writes a settings file; File ▸ Load Settings… (⌘O) loads
  one. A settings file also opens by dropping it on the app icon or the
  window, with Finder's Open With, or with `open -a rapidSTORM.app
  job-settings.txt` (as a document; passing the path with `--args` opens
  no window). The main scene is a single `Window`, not a `WindowGroup`:
  the group opened a second main window when the app was launched by
  opening a file.

* Added after mac-v0.3.0 (M3):
  * **Batch Localize** (Job menu, ⇧⌘B). Drop or add image stacks, choose how
    many run at a time, press *Start Batch*. Each stack becomes its own job
    with the job options as they were when the batch started; the input file
    and output basename follow the stack. The progress bar counts finished
    jobs; *Cancel Remaining* leaves running jobs to finish.
  * **Headless batch.** `rapidstorm-batch` sits next to the engine launcher
    inside the bundle (`Contents/Helpers/rapidSTORM Engine.app/Contents/MacOS/`,
    or `Contents/MacOS/` of the classic app): `rapidstorm-batch -j 4 -o out
    settings.txt *.tif` runs a settings file over many stacks from a
    terminal or a cluster script. Exit status is the number of failed jobs.
  * **Job name** field in the run bar. A name given before *Run* titles the
    job and names its files (`<input folder>/<name>.png`, `.txt`, …).
  * **Rename Job and Files.** The rename dialog of a finished job offers to
    rename its output files too (same folder, same endings).
  * **Open Finished Job…** (File menu, ⇧⌘O) opens a job from its
    `_settings.txt`, result image or `_loclist.txt` without running it:
    the page shows the image with the ROI and line tools, the notes, and
    *Run Again* / *Reprocess Localizations*. Dropping such a file on the
    window does the same.
  * **Reprocess Localizations** (Job menu, or the page) feeds a finished job's
    localizations file back through the outputs with the job's own settings:
    a new image, filters or binning without fitting again. It runs as an
    engine *replay job* (the only job kind that reads localization files; the
    projection output is dropped since a replay has no images), and the
    options tree is reloaded in localization mode once it starts. Outputs go
    to `<basename>-reprocessed.*`. The headless script does the same with
    `rapidstorm-batch -r settings.txt results.txt`.
  * **Maximum-intensity projection.** *Job ▸ Add Maximum-Intensity Projection
    Output* adds the engine's projection output (also under Output options ▸
    Choose output). The job writes `<basename>_MIP.tif`, the brightest value
    of each camera pixel over the stack, and the job page shows it under the
    result image.
  * **Overlay Channels…** (Job menu) composites finished jobs, and jobs opened
    from disk, as colour channels: pick a job, a colour and an opacity per
    channel, images are scaled to the finest pixel size among them and added.
    The colour key the engine draws under each picture is cropped away first
    (toggle). *Export…* writes a PNG.
* Added after mac-v0.5.0 (testers' round 3):
  * **Output files box** at the top of Output options: *Maximum intensity
    projection* as a check box (it adds or removes the engine's
    `MaximumImage` output), and the formats the result files are kept in:
    PNG and/or TIFF for the localised render, TIFF and/or PNG for the
    projection. The engine writes PNG and TIFF; after a job finishes the app
    converts to the other format and drops the one not ticked (the render's
    TIFF keeps the nm calibration via `writeTIFF`).
  * **File names**: the render is `<input>_<res>nmpx_loc.png` (for example
    `stack_10nmpx_loc.png`, `_5x10nmpx` when the axes differ) and the
    projection `<input>_MIP.tif`. `applyNamingDefaults()` sets the `ToFile`
    entries whenever the basename, the render resolution or the projection
    output changes and before *Run*; a name the user typed is left alone
    (`setDefault` records what the app set, so `set` can tell the two
    apart). `baseStem(ofOutput:)` strips the suffixes again for the sidecar
    files and for opening a finished job from its render.
  * **Projection after the run**: `rapidstorm-stack` (C, libtiff, built and
    bundled by `make-app.sh` beside `rapidstorm-bin`) reads the stack again
    and writes the maximum over all frames; *Build Projection from the
    Stack* on a finished or archived job's tab and in the Job menu, with a
    progress bar. ImageIO cannot read the OME-TIFF stacks cameras write (it
    counts the frames but fails on the first), hence the helper. 50,000
    frames of 128×128 take about 1 s. The file is stretched to 0–65535 like
    the engine's own `MaximumImage` output, so the two look alike.
  * **Stack preview** under Input options (*Preview the stack*): a slider
    and stepper through the frames, each read through the same helper and
    stretched between its 0.05 and 99.95 percentiles. The frame count takes
    a few seconds on a 2 GB stack, so the box loads only when opened.
  * **Re-localise on demand**: a resolution change on a finished job no
    longer starts a new job at once (which fired after one of the two
    fields, giving rectangular pixels). The engine re-bins as before and the
    job tab shows a banner with *Re-localise at N nm/px* (both axes as now
    set, new job tagged `-<res>nm`) and *Keep*; also *Job ▸ Re-localise at
    New Resolution*.
  * **Profile plot** (Fiji's): the window opens at 880×660 (4:3) with the
    chart at least 560×420; the averaging width is a slider (1–100 px) drawn
    on the image as a translucent band; the plot covers only the part of the
    line inside the region of interest (`ProfilePlotModel.clip`, Liang–
    Barsky), its x axis spans that length and the y axis is autoscaled
    between round bounds below the minimum and above the maximum.
  * **Movable line**: the ends of the profile line are handles (grab within
    8 screen pixels, with any tool); with the line tool the body of the line
    drags the whole line. The pointer shows a hand over a handle.
  * **Projection tools**: the projection on a job tab has the same zoom, ROI
    and line tools as the render; its ROI is in camera pixels and *Re-run on
    ROI* converts it with the camera pixel size (`PixelSizeInNM`).
  * **Menus** in sections (File: new / open / save / defaults; Job: start,
    next-run options, the job in front, several jobs, stopping); tooltips
    are the first sentence of the engine's help with the full text in the ⓘ
    popover (`SimparmNode.hint`); the job aside's hint is one line.
  * **Name**: the executable is `rapidSTORM` (was `RapidSTORM`), so crash
    reports and Activity Monitor read the project's casing, and the icon
    carries the `rapidSTORM` wordmark under the microscope.
  * **Log file**: everything *Copy Engine Log* would copy is also written to
    `~/Library/Logs/rapidSTORM/<bundle id>.log`, started afresh at each
    launch, so a tester can attach it after a crash.
* Added after mac-v0.5.0 (classic layout):
  * **One window, tabs across the top**, as in the classic front end: *Job
    options*, then one tab per job (a green dot when finished, orange while
    running, the count, a × that closes it; a running job is stopped first),
    one per job opened from disk (folder icon), and *All jobs* (the gallery).
    The sidebar is gone. A new job opens its own tab and takes the focus.
  * **Job options on one page**: Input, Engine and Output options stacked in
    boxes with small-capital headers, exactly the classic *Job options* tab,
    with the entries that sit on the job itself (thread count, …) in a
    *General* box at the end. The short list on the left only scrolls to a
    box. The bottom bar keeps the job name and *Run*.
  * **Job tab, picture first**: name, rename, progress bar and
    "Finished · 100 % · 10.2 s" in one line; the result image with its tools
    beneath; localizations, time taken, errors, input and output names and
    the buttons (Open in New Window, Rename, Reprocess Localizations, Export
    Image) in a column on the right; the per-frame plot and the projection
    folded away under disclosure rows, Notes open; the output settings the
    engine still lets you change below. The bottom bar has *Stop Job* and
    *Close Job*. Jobs opened from disk use the same layout with *Run Again*
    and *Reprocess Localizations* in the column.
* Added after mac-v0.5.0:
  * **Dropping a stack on a channel's own *Input file* field** fills that
    channel. A drop anywhere else on the window fills the first channel
    that has no file yet (it used to replace channel 1 every time, so the
    second drop made the first file "disappear").
  * **Paths from another computer.** A settings file carries the input
    files and the output basename of the machine it was saved on. Lines
    whose file or folder is not on this Mac are now left out on import and
    listed in the *Settings loaded* message; the output names then follow
    the input file you choose. *Run* also refuses to start with a missing
    input file or output folder and says which, instead of the engine's
    bare "No such file or directory" (which is what showed up after adding
    the projection output).
  * **Plot window** for the line profile, in Fiji's layout: *Plot…* under
    the strip opens "Plot of <job>", black line on white with *Gray Value*
    against *Distance (pixels)* (or µm), the values as a *List* beside it,
    *Copy*, *Save…* as CSV, a line *Width* that averages across the line as
    Fiji's does, the colour channel to read, and *Live*, which follows the
    line as you draw. The profile reads the 16-bit result file, so values
    run 0–65535 as in Fiji, not the 8-bit screen copy.
  * A click on the result image acts at once, even when the window is
    behind another.
* Added after mac-v0.4.0 (M4):
  * **Thread count.** A loaded settings file's `CPUNumber` is skipped, so a
    job uses every core of this Mac (the engine's default); the Expert option
    *Number of CPUs to use* still sets it for the session.
  * **Same file on two channels** is reported before *Run*, since that is
    usually a slip when adding a channel.
  * `macos/bench/rapidstorm-bench` and `profile.sh` time and profile the
    engine; see BENCHMARK.md.
* Added after mac-v0.2.0 (M2):
  * **Region of interest.** Under the result image, turn on *ROI* and drag a box
    on the picture. The box is kept per job in
    `<basename>-region.txt` beside the outputs and comes back when the same
    basename is opened again. The readout gives its size in pixels and in
    µm (from the binning resolution). *Zoom to ROI* fills the view with it;
    *Clear* removes it.
  * **Re-run on ROI.** Starts a new job from the finished job's own settings
    with an expression filter (`posx >= … nm && posx <= … nm && posy …`)
    so only localizations inside the box reach the outputs, written under
    `<basename>-roi` (`-roi2`, `-roi3`, … for further regions). The engine's
    localization counter in the header still counts before the filter; the
    per-frame plot and the table show the filtered set.
  * **Line profile.** The third tool under the image draws a line; a chart
    of the brightness along it appears below, in µm when the binning
    resolution is known, with *Copy Values* for a spreadsheet (and, since
    mac-v0.5.0, *Plot…* for the Fiji-style window).
  * **Colour palettes.** The engine gained Viridis, Inferno, Magma, Fire and
    Ice beside its hot, grey, fixed-hue and by-coordinate schemes (the wx
    GUI gets them too). The picker shows a swatch of each.
  * **Fiji-ready exports.** Export… as TIFF writes the pixel size in the
    resolution tags with an ImageJ description (`unit=nm`), so Fiji opens
    the render calibrated. The engine's own TIFF/PNG output carries the
    pixel size in cm (ImageJ reads that too).
  * **All jobs.** The first row under Jobs in the sidebar is a gallery of
    every job's result image; click a card to open the job, double-click
    for its own window.

* Added in mac-v0.2.0:
  * **Job names and notes.** Rename… in the sidebar's context menu, the
    pencil beside the job's title or Job ▸ Rename Job… gives a job a name
    of your own; the sidebar, the job page and the job's own window show
    it (the output files keep their names). A **Notes** box on every job
    page is saved a moment after typing stops as `<basename>-notes.txt`
    beside the job's outputs, and is read back when the same basename is
    run again.
  * **Export…** under the result image writes the rendered picture as a
    PNG (a copy of the engine's file) or an LZW-compressed TIFF.
  * **Default options.** File ▸ Save Options as Defaults stores the
    current options in `~/Library/Application Support/rapidSTORM/
    default-settings.txt`; they are applied after the shipped defaults at
    start and for every New Localization Job. File ▸ Clear Default Options
    removes the file. The wx app reads the same file.
  * **Help.** An ⓘ beside every option that the engine documents (121 of
    them) shows the engine's description in a popover; hovering shows it
    as a tooltip. The engine documents no individual choice-menu items, so
    those popovers list only the option itself.
  * **Report a Problem…** in the Help menu opens a new GitHub issue with
    the bug template and the version, build number, macOS version and Mac
    model already filled in; **Copy Engine Log** puts the last 300 lines of
    the engine's output on the clipboard for pasting into it.
  * **Steadier image.** The result picture is only reloaded once the PNG
    on disk ends with its IEND marker, so a file the engine is still
    writing no longer flashes as a half image; and it is kept centred in
    its frame until it is zoomed past the frame, so it can no longer be
    dragged around inside it.
  * The engine indicator in the toolbar is a fixed-size capsule beside the
    user-level menu instead of a bare label that could overflow.

### How settings are loaded

A settings file is the job's option tree written as protocol lines
(`in Input in … in value set X`), the same lines the engine's own
`--config` loader feeds into a fresh job. The front end does the same
over the protocol, in `Engine/SettingsImport.swift` and
`EngineModel.loadSettings`:

1. `reset` and `localization` give a fresh, bare job (no outputs), as the
   wx GUI's "Load job options" does. Replaying into the current job would
   add a second set of outputs instead.
2. Every line is sent with `in Car` in front. Two kinds are adjusted: an
   empty value for a choice (`FileType`, `ChooseTransmission`) is skipped,
   because it would clear the auto-detected file type; and an output name
   that is only a suffix (`.txt`, `-settings.txt`, which the wx GUI writes
   when no basename was set yet) is sent empty, so the engine derives it
   from the basename instead of taking it literally.
3. `cmd N nop` closes the batch; the engine answers `ack N` once every line
   before it has been processed, and the front end then reports how many
   lines were applied and quotes any the engine refused.

The engine is therefore started with `--SimparmControl` alone, and the
default job (at start-up and for ⌘N) is `dstorm-config.txt` loaded the same
way. Loading the settings saved next to a 100,000-frame two-channel job
and running it gives a localisations file byte-identical to the one the
original run wrote.
* Quitting the app quits the engine (it is sent `quit` and given three
  seconds before being terminated).

* Added for the testers' round 5 (0.5.0.5):
  * **File names.** Every file of a job follows the input's name, then the
    minimum localization strength when one is set, then (for the render) the
    pixel size: `<input>_minloc=1000_10nmpx_loc.png`,
    `<input>_minloc=1000_loclist.txt`, `<input>_minloc=1000_settings.txt`;
    the projection is `<input>_MIP.tif` (it does not depend on the threshold).
    The engine's own defaults changed with it (`_settings.txt`,
    `_loclist.txt`, `_MIP.tif` in `job/Config.cpp`,
    `localization_file/writer.cpp`, `outputs/MaximumImage.cpp`), so the wx GUI
    and the command line write the same names. `EngineModel.baseStem(ofOutput:)`
    takes any of these back to the stem, and `settingsFile(forStem:)` /
    `tableFile(forStem:)` accept the older `-settings.txt` and `.txt` too, so
    jobs from earlier builds (and from Windows) still open. The "_minloc" tag
    comes from `FitJudgingMethod`'s chosen child's `AmplitudeThreshold`, so
    `applyNamingDefaults()` also runs when either changes.
  * **Output files box** rewritten: one row per picture (Localised render,
    Projection) with the name (without extension; type or *Choose…*, an
    arrow button goes back to the automatic name) and the formats as check
    boxes, always visible and greyed while the projection is off; the
    localizations and settings names as captions. The engine's own
    "Save image to", "Write localizations to", "Write maximum projection to"
    and "Job options file" entries are hidden on the options page
    (`coveredByFilesBox`), not on job pages.
  * **Projection brightness.** One hot pixel set the whole stretch before,
    leaving the rest of the picture black. The engine's `display_normalized`
    now saturates the brightest 0.01 % of the pixels (at least ten), and
    `rapidstorm-stack mip` writes the raw maxima (as Fiji's Z projection
    does) while the app stretches 16-bit projections for display between the
    0.01 % and 99.95 % percentiles (`StackReader.displayImage(ofFile:)`, also
    used for the PNG copy).
  * **Opening finished jobs** no longer counts the table on the main thread:
    `countLocalizations(in:)` scans the bytes in 4 MB pieces in the
    background (CRLF-safe, so Windows-made tables count too) and the page
    shows "counting…" meanwhile; the pixel size is read from the settings
    file once, when the job opens. The open panel names the file to pick.
  * **Zooming with the mouse wheel**: rolled up zooms in, down zooms out,
    about the pointer, whatever the natural-scrolling setting; a trackpad's
    two-finger scroll still pans and ⌘-scroll still zooms. ⇧ with the
    region tool draws a square.
  * **Per-job view state**: `JobPage` / `ArchivedJobPage` carry `.id(...)`
    in `DetailView`, so zoom, tool and profile line no longer carry over from
    one tab to the next.
  * **Overlay**: the region and line tools work on the composite, and a
    *Custom…* tint opens the colour panel (RGB or CMYK sliders).
  * **Compare Two Jobs (Colocalisation)…** (Job menu,
    `Views/ColocalizationView.swift`): after Jaskolski et al. (2005), the
    per-pixel normalized mean deviation product on a jet map, with Icorr
    (share of pixels with positive nMDP) and Pearson's r; both renders scaled
    to the finer pixel size, colour keys cropped; optional exclusion of
    pixels dark in both; PNG export.

## Known gaps (the engine side would need small additions)

* **Closing one job**: the protocol only has `terminate_jobs` (all jobs).
  Close Job tells the job to stop and drops its tab; the engine
  keeps its finished object until it exits.
* **Live image updates** are polled (SaveImage once a second) rather than
  pushed; pushing the pixel buffer over a pipe is a bigger engine change.
* **Time taken** is measured by the front end (the engine reports no
  timing), so it is wall time including the engine's start-up of the job.
* The alignment-fitter and replay-job configurations exist in the protocol
  (`alignment_fitter`, `replay_job`) but have no menu items yet.
* No Liquid Glass materials: the app uses the standard macOS 14/15 look
  (inset grouped forms, toolbar). On macOS 26 the same SwiftUI
  controls pick up the new styling automatically; glass effects can be
  added behind `#available(macOS 26)` once the app is built with Xcode 26.
* Not notarised: it is ad-hoc signed like the other builds. Right-click ▸
  Open the first time.

## Building it

Requires Xcode 26 (Swift 6.2) on an Apple-silicon Mac, plus the engine
bundle from the Tier 1 package:

    cd tier3 && ./make-swift-app.sh /path/to/tier1/rapidSTORM.app .

`swift build` compiles the package in `RapidSTORM/`; the script then copies
the engine app into `Contents/Helpers/` and ad-hoc signs everything. For
development without bundling, set `RAPIDSTORM_ENGINE_APP` to an engine
`.app` and run the built binary directly.

## Contents of this package

* `rapidSTORM.app` — the SwiftUI front end with the engine inside
* `RapidSTORM/` — Swift package sources
* `make-swift-app.sh` — the bundling script
* `TIER3-NOTES.md` — this file
* `SHA256SUMS`
