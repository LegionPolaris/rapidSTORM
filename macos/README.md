# rapidSTORM on macOS (Apple silicon)

This directory holds everything that is specific to the macOS port; the rest
of the repository is the rapidSTORM engine with portability fixes.

| Path | Purpose |
|---|---|
| `build.sh` | One command from a clean checkout to a release: Homebrew packages, tinyxml and readsif, the engine, both apps, zips and a DMG. |
| `make-app.sh` | Wraps the installed engine into a self-contained `rapidSTORM.app` (the wxWidgets GUI, "Tier 1"). |
| `make-swift-app.sh`, `tier3/` | The SwiftUI front end ("Tier 3"), a Swift package that drives the engine over the simparm text protocol. |
| `third_party/` | Sources of tinyxml and readsif, which Homebrew does not provide, and the readsif patch. |
| `sample/` | A synthetic 30-frame test stack with its expected result, and the Lamin B1 regression test (data not included). |
| `docs/` | Build notes, what changed in each tier, the roadmap, and `TESTING.md` for testers. |
| `licenses/` | GPL-3 (rapidSTORM), LGPL-3 (readsif), list of bundled libraries. |

## Build

```sh
git clone https://github.com/LegionPolaris/rapidSTORM.git rapidstorm   # no spaces in the path
cd rapidstorm && git checkout macos
macos/build.sh            # ~30 min the first time; needs Xcode and Homebrew
open build/out/tier3/rapidSTORM.app
```

Individual steps: `macos/build.sh deps`, `third_party`, `engine`, `tier1`,
`tier3`, `package`. `CHECK=1` runs the engine's unit tests.

## Releases

Pushing a tag `mac-vX.Y.Z` makes GitHub Actions build everything on an
Apple-silicon runner and attach the zips, the DMG and `SHA256SUMS` to a
GitHub Release. The tag becomes the apps' version; the commit count is the
build number. Builds between tags carry `X.Y.Z.N`.

## Branches

- `macos`: the branch to build and release from.
- `master`: upstream `stevewolter/rapidSTORM`, untouched, for rebasing and
  for sending fixes back.
