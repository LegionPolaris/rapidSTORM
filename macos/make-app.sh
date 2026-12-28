#!/bin/bash
# make-app.sh: wrap an installed arm64 rapidSTORM build into a self-contained rapidSTORM.app.
#
#   make-app.sh <install-prefix> <output-dir> [icon: .icns, .png or .ico]
#
# The bundle carries every non-system dylib the binary and the GraphicsMagick
# coder modules link against, GraphicsMagick's config files, the Ghostscript
# Type 1 fonts GraphicsMagick annotates with, and rapidSTORM's default config.
# Nothing in the result refers to /opt/homebrew, so it runs on a Mac without
# Homebrew. Everything is ad-hoc signed; see BUILD-NOTES.md for Gatekeeper.
set -euo pipefail

PREFIX=${1:?usage: $0 <install-prefix> <output-dir> [icon]}
OUT=${2:?usage: $0 <install-prefix> <output-dir> [icon]}
SRC_ICON=${3:-}
VERSION=${VERSION:-3.3.2}
BUILD_NUMBER=${BUILD_NUMBER:-$VERSION}

BREW=$(brew --prefix)
GM=$(brew --prefix graphicsmagick)
GS_FONTS=$BREW/share/ghostscript/fonts
# GraphicsMagick coders: the output formats rapidSTORM can write plus what its
# renderer uses internally (xc for solid fills, null/txt/gray/rgb for probes).
CODERS="png jpeg tiff bmp gif pnm miff xc txt null gray rgb"

APP=$OUT/rapidSTORM.app
C=$APP/Contents
WORK=$(mktemp -d "${TMPDIR:-/tmp}/make-app.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Frameworks" "$C/Resources/rapidstorm" \
         "$C/Resources/gm/config" "$C/Resources/gm/coders" "$C/Resources/fonts"

# --- payload -----------------------------------------------------------------
cp "$PREFIX/bin/rapidstorm" "$C/MacOS/rapidstorm-bin"
cp "$(dirname "$0")/rapidstorm-batch" "$C/MacOS/rapidstorm-batch"
chmod 755 "$C/MacOS/rapidstorm-batch"
# The stack reader the SwiftUI front end uses for the frame preview and the
# projection after a run; it links the same libtiff as the engine.
clang -O2 -Wall -I"$BREW/include" -L"$BREW/lib" -ltiff -o "$C/MacOS/rapidstorm-stack" "$(dirname "$0")/stack/rapidstorm-stack.c"
cp "$PREFIX/share/rapidstorm/"* "$C/Resources/rapidstorm/"
[ -d "$PREFIX/share/doc/rapidstorm" ] && cp -R "$PREFIX/share/doc/rapidstorm" "$C/Resources/doc"

for c in $CODERS; do
    cp "$GM/lib/GraphicsMagick/modules-Q16/coders/$c.so" \
       "$GM/lib/GraphicsMagick/modules-Q16/coders/$c.la" "$C/Resources/gm/coders/"
done
# libltdl opens an installed module through its libdir first, which would load
# Homebrew's copy of the coder (and a second libGraphicsMagick) on a machine
# that has Homebrew. Mark the modules as uninstalled so ltdl uses the .so next
# to the .la file.
sed -i '' -e "s/^installed=yes/installed=no/" -e "s|^libdir=.*|libdir=''|" "$C"/Resources/gm/coders/*.la
cp "$GM"/lib/GraphicsMagick/config/*.mgk "$GM"/share/GraphicsMagick/config/*.mgk "$C/Resources/gm/config/"
# type-ghostscript.mgk names fonts by absolute path; the launcher fills in the
# bundle's own font directory at run time from this template.
sed "s|$GS_FONTS|@FONTS@|g; s|$(readlink -f "$GS_FONTS")|@FONTS@|g" \
    "$GM/lib/GraphicsMagick/config/type-ghostscript.mgk" > "$C/Resources/gm/config/type-ghostscript.mgk.in"
rm "$C/Resources/gm/config/type-ghostscript.mgk"
grep -q '/opt/homebrew' "$C/Resources/gm/config/type-ghostscript.mgk.in" && { echo "font paths not templated"; exit 1; }
cp "$GS_FONTS"/* "$C/Resources/fonts/"

# --- launcher ----------------------------------------------------------------
cat > "$C/MacOS/rapidstorm" <<'EOF'
#!/bin/sh
# rapidSTORM launcher: point GraphicsMagick and rapidSTORM at this bundle's
# resources, then replace this shell with the real binary.
HERE=$(cd "$(dirname "$0")" && pwd)
RES=$(cd "$HERE/../Resources" && pwd)

# GraphicsMagick wants absolute font paths; write them into a per-user copy.
CACHE="${TMPDIR:-/tmp}/rapidstorm-gm-config-$(id -u)"
mkdir -p "$CACHE"
FONTS_ESC=$(printf '%s' "$RES/fonts" | sed 's/[&|\\]/\\&/g')
sed "s|@FONTS@|$FONTS_ESC|g" "$RES/gm/config/type-ghostscript.mgk.in" > "$CACHE/type-ghostscript.mgk.tmp" \
    && mv -f "$CACHE/type-ghostscript.mgk.tmp" "$CACHE/type-ghostscript.mgk"

export MAGICK_CONFIGURE_PATH="$CACHE:$RES/gm/config"
export MAGICK_CODER_MODULE_PATH="$RES/gm/coders"
export RAPIDSTORM_DATA_DIR="$RES/rapidstorm"
exec "$HERE/rapidstorm-bin" "$@"
EOF
chmod 755 "$C/MacOS/rapidstorm"

# --- icon --------------------------------------------------------------------
# A ready-made .icns is used as it is; a .png or .ico is scaled into one.
ICON_KEY=
if [ -n "$SRC_ICON" ] && [ -f "$SRC_ICON" ]; then
    case "$SRC_ICON" in
    *.icns)
        cp "$SRC_ICON" "$C/Resources/rapidSTORM.icns" ;;
    *)
        mkdir -p "$WORK/rapidSTORM.iconset"
        if python3 -I -c 'import PIL' 2>/dev/null; then
            python3 -I - "$SRC_ICON" "$WORK/icon.png" <<'EOF'
import sys
from PIL import Image
im = Image.open(sys.argv[1])
best = max(im.ico.sizes(), key=lambda s: s[0]) if hasattr(im, "ico") else im.size
im = im.ico.getimage(best) if hasattr(im, "ico") else im
im.convert("RGBA").save(sys.argv[2])
EOF
        else
            sips -s format png "$SRC_ICON" --out "$WORK/icon.png" >/dev/null
        fi
        for s in 16 32 128 256 512; do
            sips -z $s $s "$WORK/icon.png" --out "$WORK/rapidSTORM.iconset/icon_${s}x${s}.png" >/dev/null
            d=$((s * 2))
            sips -z $d $d "$WORK/icon.png" --out "$WORK/rapidSTORM.iconset/icon_${s}x${s}@2x.png" >/dev/null
        done
        iconutil -c icns "$WORK/rapidSTORM.iconset" -o "$C/Resources/rapidSTORM.icns" ;;
    esac
    ICON_KEY="    <key>CFBundleIconFile</key>
    <string>rapidSTORM</string>"
fi

# --- dylibs: copy the closure into Frameworks and rewrite install names ------
python3 -I - "$APP" "$C/MacOS/rapidstorm-bin" "$C/MacOS/rapidstorm-stack" "$C"/Resources/gm/coders/*.so <<'EOF'
import os, shutil, subprocess, sys

app = sys.argv[1]
binaries = [f for f in sys.argv[2:] if not f.endswith(".so")]
modules = [f for f in sys.argv[2:] if f.endswith(".so")]
binary = binaries[0]
fw = os.path.join(app, "Contents", "Frameworks")

def deps(path):
    out = subprocess.run(["otool", "-L", path], capture_output=True, text=True, check=True).stdout
    return [line.split()[0] for line in out.splitlines()[1:]]

def external(d):
    """A dependency we must bundle: anything outside the OS, including @rpath
    references between Homebrew libraries."""
    return not (d.startswith("/usr/lib/") or d.startswith("/System/"))

# Closure of non-system libraries. One file may be referenced under several
# names (libwx_baseu-3.4.dylib and libwx_baseu-3.4.0.0.0.dylib are the same
# file), so key by real path and map every alias onto one bundled name.
def rpaths(path):
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True, check=True).stdout
    lines = out.splitlines()
    return [lines[i + 2].split()[1] for i, l in enumerate(lines) if "LC_RPATH" in l]

def resolve(d, referrer):
    """Absolute source path for dependency d of file referrer, or None."""
    if d.startswith("@"):
        base = os.path.basename(d)
        here = os.path.dirname(os.path.realpath(referrer))
        cands = [os.path.join(here, base)]
        for rp in rpaths(referrer):
            cands.append(os.path.join(rp.replace("@loader_path", here), base))
        return next((c for c in cands if os.path.exists(c)), None)
    return d if os.path.exists(d) else None

name_of = {}      # realpath -> bundled basename
alias = {}        # referenced basename -> bundled basename
todo = binaries + modules
while todo:
    f = todo.pop()
    for d in deps(f):
        if not external(d):
            continue
        src = resolve(d, f)
        if src is None:
            sys.exit(f"cannot resolve dependency {d} (needed by {f})")
        real = os.path.realpath(src)
        base = os.path.basename(d)
        if real not in name_of:
            name_of[real] = base
            todo.append(real)
        alias[base] = name_of[real]

for real, base in name_of.items():
    dst = os.path.join(fw, base)
    shutil.copy2(real, dst)
    os.chmod(dst, 0o755)

def rewrite(path, is_dylib, rpath):
    cmd = ["install_name_tool"]
    if is_dylib:
        cmd += ["-id", "@rpath/" + os.path.basename(path)]
    for d in deps(path):
        if external(d):
            cmd += ["-change", d, "@rpath/" + alias[os.path.basename(d)]]
    cmd += ["-add_rpath", rpath, path]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"install_name_tool failed on {path}:\n{r.stderr}")

for b in binaries:
    rewrite(b, False, "@executable_path/../Frameworks")
for m in modules:
    rewrite(m, True, "@loader_path/../../../Frameworks")
for base in name_of.values():
    rewrite(os.path.join(fw, base), True, "@loader_path")
print(f"bundled {len(name_of)} libraries into Contents/Frameworks")
EOF

# --- Info.plist --------------------------------------------------------------
# The floor is the highest minimum of the binary and the bundled libraries
# (Homebrew bottles are built for the OS they were installed on).
MINOS=$(for f in "$C/MacOS/rapidstorm-bin" "$C"/Frameworks/*.dylib; do
            otool -l "$f" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}'
        done | sort -t. -k1,1n -k2,2n | tail -1)
cat > "$C/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>rapidSTORM</string>
    <key>CFBundleExecutable</key>
    <string>rapidstorm</string>
$ICON_KEY
    <key>CFBundleIdentifier</key>
    <string>org.rapidstorm.rapidSTORM</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>rapidSTORM</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.education</string>
    <key>LSArchitecturePriority</key>
    <array><string>arm64</string></array>
    <key>LSMinimumSystemVersion</key>
    <string>${MINOS:-15.0}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF
echo -n 'APPL????' > "$C/PkgInfo"

# --- sign --------------------------------------------------------------------
find "$C/Frameworks" "$C/Resources/gm/coders" \( -name '*.dylib' -o -name '*.so' \) -print0 \
    | xargs -0 -n1 codesign --force --sign - 2>&1 | grep -v 'replacing existing signature' || true
codesign --force --sign - "$C/MacOS/rapidstorm-bin"
codesign --force --sign - "$C/MacOS/rapidstorm-stack"
codesign --force --sign - "$C/MacOS/rapidstorm-batch"
codesign --force --sign - "$APP"

# --- checks ------------------------------------------------------------------
if find "$C" -type f \( -name '*.dylib' -o -name '*.so' -o -name 'rapidstorm-bin' -o -name 'rapidstorm-stack' \) -print0 \
     | xargs -0 otool -L | grep -E '^\s+(/opt/|/private/|/Users/)' ; then
    echo "ERROR: unbundled library references remain"; exit 1
fi
codesign --verify --deep --strict "$APP"
echo "built $APP ($(du -sh "$APP" | cut -f1))"
