# rapidSTORM for macOS: development, versioning and tester plan

Written 2026-12-26 against the wishlist of 2026-12-25.

## 1. Where things stand

| Piece | State |
|---|---|
| Engine (rapidstorm-bin, C++) | Upstream `stevewolter/rapidstorm` master (f912ad56, "3.3.2") plus `rapidstorm-macos-arm64.patch` (42 files). The patch applies cleanly to upstream HEAD. |
| Tier 1 app (wx GUI) | `tier1/rapidSTORM.app`, ad-hoc signed, bundles 32 Homebrew dylibs (built for macOS 15+). |
| Tier 3 app (SwiftUI front end) | `tier3/RapidSTORM` Swift package, ~2,100 lines, wraps the Tier 1 bundle's engine; app targets macOS 14+, but inherits the 15+ floor from the dylibs. |
| Build reproducibility | None yet. The library prefix and the patched working tree lived in a scratch folder that was cleared by the OS upgrade (this Mac is now on macOS 27.3). Only the patch, the two app bundles and the notes survive. Re-creating the build is the first job, and a Git repository with a one-command build script is how it stays re-creatable. |
| Signing | Only a free "Apple Development" certificate is on this Mac. It cannot notarize, so testers get Gatekeeper warnings until a paid Developer ID is available. |

## 2. Git: one repository, one branch to ship from

**Repository.** A fork of `stevewolter/rapidstorm` on GitHub (upstream is GPL-3, so a public repository is the natural fit and a fork keeps the upstream link for sending the engine fixes back). Default branch `macos`. Upstream `master` tracked as the `upstream` remote.

**Layout** (engine tree unchanged at the top level, everything Mac-specific under one directory):

```
rapidstorm/                  upstream engine tree with the macOS patch applied as commits
  macos/
    build.sh                 one command: brew deps -> readsif/tinyxml -> engine -> Tier 1 app -> Tier 3 app -> zips
    make-app.sh              (moved from build/)
    make-swift-app.sh
    tier3/RapidSTORM/        Swift package
    third_party/             readsif + tinyxml tarballs and patches
    icon/                    source artwork + generated .icns
    docs/                    BUILD-NOTES, TIER1-NOTES, TIER3-NOTES, TESTING, this file
  .github/workflows/
    ci.yml                   build on every push/PR (Swift app always; engine when macos/ or engine files change)
    release.yml              on tag: build both apps on an arm64 runner, attach zips + SHA256SUMS to a GitHub Release
  .github/ISSUE_TEMPLATE/bug.yml
```

**Commits.** The existing patch is split into themed commits (build system, GUI crash fixes, Tier 1 polish, …) so each can be reviewed and, where it is not Mac-specific, offered upstream as a PR.

**Versioning.** Tags `mac-v0.1.0`, `mac-v0.2.0`, …, independent of the engine's 3.3.2. `build.sh` stamps the tag into both apps' `CFBundleShortVersionString` (and the commit count into `CFBundleVersion`), and the About panel and the Tier 3 "Report a problem" item show it, so a tester report always says which build it came from.

**Branching.** Feature branches, PRs into `macos`, CI must pass. Small enough team that no further ceremony is needed.

## 3. Letting a tester try builds easily

### Phase A: now, no cost

1. **GitHub Releases** built by `release.yml` on every tag: `rapidSTORM-tier3-<ver>.zip`, `rapidSTORM-tier1-<ver>.zip`, `SHA256SUMS`. A tester bookmarks the Releases page.
2. **DMG instead of zip** for the Tier 3 app (background image with a "drag to Applications" arrow, made with `create-dmg`). This also stops the app being run from inside Downloads, which triggers App Translocation (the read-only launch that was behind the earlier "can't save config" report).
3. **TESTING.md** with the three steps a tester needs: install to Applications; first launch via right-click ▸ Open, and on macOS 15+ System Settings ▸ Privacy & Security ▸ "Open Anyway"; where the outputs go.
4. **In-app "Help ▸ Report a problem…"** (Tier 3): opens a prefilled GitHub issue with app version, macOS version, engine log tail and the job's `-settings.txt` attached to the clipboard. The issue template asks for a crash report when there is one.
5. Build on the **oldest arm64 runner GitHub offers** so the bundled dylibs' minimum macOS is as low as possible (a local build on this Mac now produces macOS 27 bottles; the current bundles need 15+).

### Phase B: when an Apple Developer Program membership (US$99/yr) is available

6. **Developer ID + notarization** in `release.yml` (`notarytool`, secrets in the repo). Downloads then open with a double-click, no Gatekeeper detour.
7. **Sparkle** in the Tier 3 app, appcast generated from GitHub Releases: testers get "A new version is available" inside the app. Tier 1 keeps manual downloads.

Not recommended: TestFlight for Mac (needs the paid program anyway, plus App Store style packaging of an app that spawns an engine process and 32 dylibs) and a Homebrew cask (testers need Homebrew; Gatekeeper warnings remain until notarization).

## 4. Where new work goes

The engine is shared, so anything done in C++ (speed, metadata, LUTs, MIP, batch) helps both tiers. For the GUI the recommendation is: **Tier 1 gets fixes and polish only; new features go to Tier 3**, where they cost a fraction of the wx equivalent. If Tier 1 is to stay the daily tool for a while, the items marked "T1" below are the ones worth doing there.

## 5. Wishlist mapped to tiers, with effort

S = up to a day, M = a few days, L = a week or more.

| Wishlist item | Engine | Tier 1 (wx) | Tier 3 (Swift) | Notes |
|---|---|---|---|---|
| Faster localisations / renders | M–L | | done | `macos/bench/rapidstorm-bench` + `profile.sh`; numbers in BENCHMARK.md. Engine is compute-bound and scales with threads: saved CPUNumber dropped on load (all cores), -O3/LTO no gain; the testers' two-channel settings join a second stack (twice the frames). |
| Icon (test image with microscope) | | S | S | One `.icns` shared by both apps. |
| Fix render flickering | | S–M | S | T3: reload only when the result file is complete (size stable / written then renamed), double-buffer the canvas. T1: wx image window redraw. |
| ROI box on render + zoom to ROI | | L | done | T3 shipped after mac-v0.2.0: drag to draw, "Zoom to ROI", kept per job; "Re-run on ROI" filters the localizations to the box as a new job. |
| Job gallery | | | done | Grid of result thumbnails, click to open the job or its window. |
| Drag/drop input files | | S–M | done | T3 shipped 2026-12-25. |
| Naming menu (in-app name applies to files) | | | done | T3: job name field in the run bar drives the output basename; "Rename Job and Files" renames a finished job's outputs. |
| Batch localise/render | S | | done | T3 Batch Localize window (N at a time, options snapshotted at start); headless `rapidstorm-batch` script shipped in both bundles. |
| Save render as TIFF / PNG | | S | S | Engine picks the format from the extension already; add an Export… panel with format and bit depth. |
| Load localisation list for reprocessing; open old jobs | | | done | T3: "Open Finished Job…" rebuilds a page from `_settings.txt` + outputs; "Reprocess Localizations" runs the `_loclist.txt` back through the outputs as a replay job (`rapidstorm-batch -r` headless). |
| Image details in metadata (pixel size, resolution) | S–M | | | Write PNG pHYs / TIFF resolution tags and an ImageJ-readable description from the binning resolution, so Fiji opens renders with the right scale. Both tiers benefit. |
| Multi-channel overlay / merge | | | done | T3 "Overlay Channels…": per-channel colour and opacity, scaled by pixel size, additive composite, PNG export. |
| Window/job renaming | | S | S | |
| Window/job notes field | | | S | Stored beside the outputs as `<basename>-notes.txt`. |
| "Engine ready" indicator overflowing | | | S | |
| Tidy/unify GUI, label alignment | | M | S–M | One style pass per tier; T3 picker and status controls aligned with the Beginner/Expert menu. |
| Result image fixed in its window | | S–M | S | Pan only when zoomed past fit; centred otherwise. |
| LUT / colour palette picker, heat LUTs | M | S | S | New schemes in the engine's `viewer/colour_schemes` (viridis, inferno, fire, ice, …); pickers with swatches in both GUIs. |
| Quick tools: ROI, line profile histogram | | L | done | Line tool on the canvas, profile in Swift Charts from the 16-bit result file; *Plot…* opens a Fiji-style plot window (list, copy, save, line width, live). |
| Save default startup settings | | S | S | "Save as default" to Application Support; loaded at launch. |
| Info icons and dropdown descriptions | | S | S–M | The simparm protocol already carries `help` and per-choice `desc`; show them as help popovers and tooltips. |
| Maximum-intensity projection of inputs | done | | done | Engine `MaximumImage` output writes `<basename>_MIP.tif`; T3 adds it from the Job menu and shows it under the render. |

## 6. Milestones

**M0, repository and reproducible build (first).** Fork and push; `build.sh` that rebuilds everything from a clean Mac with Homebrew; CI and release workflows; TESTING.md and the issue template; tag `mac-v0.1.0` from the current Tier 1 and Tier 3 bundles so the tester has a download today, then `mac-v0.1.1` once CI produces its own.

**M1, quick wins** (done, mac-v0.2.0). Icon; flicker fix; engine-ready indicator; alignment pass; fixed image framing; job/window renaming and notes; Export as PNG/TIFF; default startup settings; help popovers; Tier 1 drag-and-drop and renaming; "Report a problem".

**M2, image tools** (done, mac-v0.3.0). ROI draw, zoom and re-run; line profile; LUT picker with new engine LUTs; output metadata; job gallery.

**M3, workflow** (done, mac-v0.4.0). Batch mode and headless script; open old jobs and reprocess localisation lists; naming menu; MIP output; multi-channel overlay.

**M4, performance** (done, mac-v0.5.0). Benchmark harness and sampler profile; thread-count default fixed; compiler-flag variants measured (no gain); the two-channel settings explained; same-file warning. See BENCHMARK.md.

**Continuous.** Tester feedback through Issues; notarization and Sparkle as soon as a Developer ID exists; engine fixes offered upstream.
