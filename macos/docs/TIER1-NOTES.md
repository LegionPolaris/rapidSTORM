# rapidSTORM 3.3.2 for macOS (arm64) — Tier 1 GUI prototype

This build is the macOS handoff build plus the "Tier 1" interface
changes: the same wxWidgets front end, restyled from inside wxWidgets
without touching the engine or the simparm protocol. Results are
unchanged (the sample stack still gives 146 localisations).

## What changed in the job window

* **Section cards.** Every option group ("Input options", "rapidSTORM
  engine", "Output options", nested "File" etc.) is drawn as a rounded,
  inset card with an uppercase grey header, using the system list
  colour in light mode and a lightened panel colour in dark mode.
* **Section sidebar.** A list on the left names the top-level sections
  of the page; selecting one scrolls the page to that card.
* **Bottom action bar.** The Run button sits in a fixed bar under the
  page, separated by a rule, so it is reachable at any window size
  and any user level. (It is deliberately not the default button:
  Return in a text field must commit the field, not start the job.)
* **Layout.** Labels are right-aligned against their fields, rows have
  more breathing room, the page scrolls vertically only, and the
  initial window is 960×1000 (clamped to the screen). Text fields and
  choice menus no longer force the page wider than the window, so the
  units column and the "Select" button are visible without resizing.

## Added in mac-v0.2.0

* **Job ▸ Rename tab …** renames the selected tab.
* **Job ▸ Save as default options** stores the selected tab's options in
  `~/Library/Application Support/rapidSTORM/default-settings.txt`, which
  then replaces the shipped `dstorm-config.txt` as the starting point of
  the first tab and of Job ▸ Localization ▸ Default; **Reset default
  options** removes it. The SwiftUI app uses the same file.
* **Drag and drop.** A settings file dropped on the window opens as a new
  job options tab; an image stack (.tif/.tiff/.sif/.stk/.ome) opens a
  default tab with that file as the input.
* Both apps carry the new icon (`macos/icon/`).

## Bug fix included

* Quitting while a finished job's image window was still open crashed
  (the window's close handler told the dying job to clear its "show
  output" setting, whose checkbox was already destroyed). Image
  windows now close silently during quit.
* Closing a job's tab and then its result image window crashed (the
  tab's close button deleted the job's widgets without stopping the
  job, and the image window's close handler later reached the deleted
  "show output" checkbox). Closing a tab now stops its job and parks
  the page until the job lets go of it; the checkbox also forgets its
  node when destroyed.

## Not changed (candidates for Tier 2/3)

* The running-job tab is still a flat list: its groups are simparm
  Objects, not Groups, so they get no cards.
* The sidebar does not follow the scroll position; it only jumps.
* No native toolbar, sidebar styling or Liquid Glass materials: those
  need Cocoa calls outside wxWidgets (Tier 2) or a new front end (Tier 3).

## Files touched for Tier 1 (all under simparm/wx_ui/)

Node.h, Node.cpp (section flag on full-width lines); Sizer.h, Sizer.cpp
(borders, label alignment, action line); WindowNode.h (action bar);
RootNode.cpp (initial size); GroupNode.h, GroupNode.cpp (Card);
ScrolledWindowNode.h, ScrolledWindowNode.cpp (SectionList sidebar,
padding, vertical scrolling); TextfieldNode.cpp, ChoiceNode.cpp (minimum
widths); App.h, App.cpp, image_window/ImageWindow.cpp (quit fix);
ScrolledTabNode.cpp, CheckboxNode.cpp (tab-close fix).

## Contents of this package

* `rapidSTORM.app` — the Tier 1 build (arm64, self-contained, ad-hoc
  signed). Open with right-click > Open the first time if Gatekeeper
  objects.
* `rapidstorm-macos-arm64-tier1.patch` — all macOS changes against
  upstream master, including Tier 1.
* `TIER1-NOTES.md` — this file.
* `SHA256SUMS`
