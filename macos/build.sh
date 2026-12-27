#!/bin/bash
# build.sh: build rapidSTORM for Apple-silicon macOS from a clean checkout.
#
#   macos/build.sh [step ...]      steps: deps third_party engine tier1 tier3 package
#   macos/build.sh                 = all steps in that order
#
# Everything lands under build/ in the repository root:
#   build/prefix    tinyxml and readsif (built here, not in Homebrew)
#   build/install   the engine (make install)
#   build/out       rapidSTORM.app (Tier 1, wx GUI) and tier3/rapidSTORM.app (SwiftUI)
#   build/dist      zips, a DMG and SHA256SUMS for a release
#
# Environment: JOBS (parallel make, default: all cores), CHECK=1 (run make check),
# VERSION / BUILD_NUMBER (default from `git describe --match 'mac-v*'`).
# The engine is built in-tree with autotools, which cannot cope with spaces in
# the path: clone to a path without spaces.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
case "$ROOT" in *" "*) echo "error: the checkout path contains a space; autotools cannot build here: $ROOT" >&2; exit 1;; esac
BREW=$(brew --prefix)
P=$ROOT/build/prefix
INSTALL=$ROOT/build/install
OUT=$ROOT/build/out
DIST=$ROOT/build/dist
TP=$ROOT/macos/third_party
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}

# Version: mac-v1.2.3 -> 1.2.3; between tags 1.2.3-4-gabcdef -> 1.2.3.4; no tag -> 0.0.0
describe=$(git -C "$ROOT" describe --tags --match 'mac-v*' 2>/dev/null || echo "mac-v0.0.0")
VERSION=${VERSION:-$(echo "$describe" | sed -E 's/^mac-v//; s/-([0-9]+)-g[0-9a-f]+$/.\1/; s/-dirty$//')}
BUILD_NUMBER=${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)}
export VERSION BUILD_NUMBER

export PKG_CONFIG_PATH="$BREW/lib/pkgconfig:$BREW/opt/eigen@3/share/pkgconfig:$P/lib/pkgconfig"
export CPPFLAGS="-I$BREW/include -I$P/include -DNDEBUG"
export LDFLAGS="-L$BREW/lib -L$P/lib"
export CXXFLAGS="${CXXFLAGS:--O2 -g0}" CFLAGS="${CFLAGS:--O2 -g0}"
export ACLOCAL_PATH="$BREW/share/aclocal" LIBTOOLIZE=glibtoolize
export PATH="$BREW/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0}   # the bundled Homebrew libraries set the real floor

log() { printf '\n==> %s\n' "$*"; }

step_deps() {
    log "Homebrew packages"
    local pkgs="autoconf automake libtool autoconf-archive pkg-config boost eigen@3 gsl libtiff graphicsmagick wxwidgets docbook ghostscript"
    local missing=""
    for p in $pkgs; do brew list --versions "$p" >/dev/null 2>&1 || missing="$missing $p"; done
    [ -z "$missing" ] || brew install $missing
    brew list --versions $pkgs
}

step_third_party() {
    mkdir -p "$P/lib/pkgconfig" "$P/include" "$ROOT/build/tp"
    if [ ! -f "$P/lib/libtinyxml.a" ]; then
        log "tinyxml 2.6.2 (static, TIXML_USE_STL)"
        rm -rf "$ROOT/build/tp/tinyxml" && tar xzf "$TP/tinyxml_2.6.2.orig.tar.gz" -C "$ROOT/build/tp"
        ( cd "$ROOT/build/tp/tinyxml"
          for f in tinyxml tinyxmlparser tinyxmlerror tinystr; do c++ $CXXFLAGS -DTIXML_USE_STL -c $f.cpp -o $f.o; done
          ar rcs "$P/lib/libtinyxml.a" tinyxml.o tinyxmlparser.o tinyxmlerror.o tinystr.o
          { echo '#ifndef TIXML_USE_STL'; echo '#define TIXML_USE_STL'; echo '#endif'; cat tinyxml.h; } > "$P/include/tinyxml.h"
          cp tinystr.h "$P/include/" )
        cat > "$P/lib/pkgconfig/tinyxml.pc" <<PC
prefix=$P
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: TinyXML
Description: TinyXML, built for rapidSTORM with TIXML_USE_STL
Version: 2.6.2
Libs: -L\${libdir} -ltinyxml
Cflags: -I\${includedir} -DTIXML_USE_STL
PC
    fi
    if [ ! -f "$P/lib/libreadsif.dylib" ]; then
        log "readsif 1.4.0"
        rm -rf "$ROOT/build/tp/readsif-1.4.0" && tar xzf "$TP/readsif_1.4.0.orig.tar.gz" -C "$ROOT/build/tp"
        ( cd "$ROOT/build/tp/readsif-1.4.0"
          patch -p1 < "$TP/readsif-macos.patch"
          cp "$(automake --print-libdir)/config.guess" "$(automake --print-libdir)/config.sub" .
          chmod +x configure install-sh config.guess config.sub depcomp missing 2>/dev/null || true   # the tarball lost its modes
          ./configure --prefix="$P" --disable-static >configure.log
          make -j"$JOBS" >make.log && make install >install.log )
    fi
}

step_engine() {
    log "rapidSTORM engine (configure)"
    cd "$ROOT"
    [ -e README ] || ln -sf README.md README
    autoreconf -fi
    ./configure --prefix="$INSTALL" --enable-specialized-fitters --disable-override-check --disable-documentation
    log "rapidSTORM engine (make -j$JOBS)"
    make -j"$JOBS"
    if [ "${CHECK:-0}" = 1 ]; then log "make check"; make check; fi
    rm -rf "$INSTALL" && make install
    "$INSTALL/bin/rapidstorm" --help >/dev/null && echo "engine built: $INSTALL/bin/rapidstorm"
}

step_tier1() {
    log "Tier 1 app (wx GUI) $VERSION ($BUILD_NUMBER)"
    mkdir -p "$OUT"
    "$ROOT/macos/make-app.sh" "$INSTALL" "$OUT" "$ROOT/macos/icon/rapidSTORM.icns"
}

step_tier3() {
    log "Tier 3 app (SwiftUI) $VERSION ($BUILD_NUMBER)"
    mkdir -p "$OUT/tier3"
    "$ROOT/macos/make-swift-app.sh" "$OUT/rapidSTORM.app" "$OUT/tier3"
}

step_package() {
    log "packages $VERSION"
    rm -rf "$DIST" && mkdir -p "$DIST"
    mkzip() { ditto -c -k --keepParent --norsrc --noextattr --noacl --noqtn "$1" "$2"; }
    mkzip "$OUT/rapidSTORM.app" "$DIST/rapidSTORM-tier1-$VERSION-macos-arm64.zip"
    mkzip "$OUT/tier3/rapidSTORM.app" "$DIST/rapidSTORM-tier3-$VERSION-macos-arm64.zip"
    # DMG of the Tier 3 app with an Applications link, so it is installed rather
    # than run from Downloads (which would trigger App Translocation).
    local stage="$ROOT/build/dmg"
    rm -rf "$stage" && mkdir -p "$stage"
    cp -R "$OUT/tier3/rapidSTORM.app" "$stage/" && ln -s /Applications "$stage/Applications"
    cp "$ROOT/macos/docs/TESTING.md" "$stage/READ ME FIRST.md"
    hdiutil create -quiet -volname "rapidSTORM $VERSION" -srcfolder "$stage" -ov -format UDZO "$DIST/rapidSTORM-$VERSION-macos-arm64.dmg"
    ( cd "$DIST" && shasum -a 256 * > SHA256SUMS )
    ls -la "$DIST"
}

steps=${*:-"deps third_party engine tier1 tier3 package"}
for s in $steps; do "step_$s"; done
log "done ($VERSION, build $BUILD_NUMBER)"
