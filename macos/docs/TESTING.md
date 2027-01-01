# Trying a rapidSTORM for macOS build

Thanks for testing. Each build is published on the repository's Releases page
and comes in two flavours; both contain the same analysis engine.

| File | What it is |
|---|---|
| `rapidSTORM-<version>-macos-arm64.dmg` | **Start here.** The new SwiftUI front end ("Tier 3"), as a disk image. |
| `rapidSTORM-tier3-<version>-macos-arm64.zip` | The same app as a zip. |
| `rapidSTORM-tier1-<version>-macos-arm64.zip` | The classic wxWidgets interface, restyled ("Tier 1"). |
| `SHA256SUMS` | Checksums, if you want to verify a download. |

Requirements: an Apple-silicon Mac (M1 or later) with macOS 15 or later.
Nothing else needs to be installed.

## Install

1. Open the `.dmg` and drag **rapidSTORM** onto the **Applications** link.
   (For a zip: unzip it and drag the app to Applications.) Please do run it
   from Applications and not from Downloads or the disk image: macOS runs apps
   from those places in a read-only sandbox, and the app then cannot save
   settings next to your data.
2. The builds are signed ad hoc, not notarized by Apple, so the first launch
   is blocked. Either:
   - right-click the app, choose **Open**, and confirm; on macOS 15 and later
     also go to **System Settings ▸ Privacy & Security**, scroll down and click
     **Open Anyway**, then open the app again; or
   - run once in Terminal:
     `xattr -dr com.apple.quarantine /Applications/rapidSTORM.app`
3. Later versions replace the app in Applications the same way. Your settings
   files are not touched.

## A first job

1. Drop an image stack (`.tif`) on the window, or use **Choose…** next to
   "Input file". The output basename is filled in from the input file.
2. Set the pixel size and, under **rapidSTORM engine**, the threshold.
3. Press **Run** (or **Job ▸ Run**). The job appears in the sidebar with its
   state, time taken and a live plot of localisations per frame; the rendered
   image appears below when the job has finished.
4. Outputs go next to the input: `<basename>_loclist.txt` (localisations),
   `<basename>.png` (image) and `<basename>_settings.txt` (the job's settings,
   which can be dropped on the window to repeat the job). Builds before
   0.5.0.5 wrote `.txt` and `-settings.txt`; both are still read.

## Reporting a problem

In the SwiftUI app, **Help ▸ Report a Problem…** opens the issue form with
the version and system fields filled in, and **Help ▸ Copy Engine Log**
copies the engine's recent output for pasting into it. Otherwise open an
issue on the repository (the **Bug report** template asks for what is
needed) with:

- the version from **rapidSTORM ▸ About rapidSTORM** and your macOS version;
- what you did, what you expected and what happened;
- the job's `_settings.txt` if a job was involved;
- if the app crashed: the report from **Console ▸ Crash Reports** (or
  `~/Library/Logs/DiagnosticReports`), named `RapidSTORM-…` or `rapidstorm-bin-…`.

Feature requests are welcome in the same place; the current list is in
`ROADMAP.md`.
