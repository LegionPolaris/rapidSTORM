#!/bin/sh
# Run rapidSTORM on the Lamin B1 test acquisition and compare with the reference result.
#
#   ./run-lamin-b1.sh <folder with the two .ome.tif files> [path/to/rapidSTORM.app]
#
# The acquisition is 100,000 frames of 128x128 pixels in two MicroManager
# files of 50,000 frames each (3.7 GB in all), which is why it is not in this
# package. The job is the one saved alongside the reference run: the two
# files as two channels joined in time, Average spot finder, GUF fitter,
# fixed threshold. It takes a few minutes on an M-series Mac and writes
# about 1.7 million localisations (a 100 MB text file).
set -e
cd "$(dirname "$0")"
DATA=${1:?usage: $0 <folder with the .ome.tif files> [rapidSTORM.app]}
APP=${2:-/Applications/rapidSTORM.app}
BIN="$APP/Contents/MacOS/rapidstorm"
[ -x "$BIN" ] || { echo "rapidSTORM.app not found at $APP (pass its path as the second argument)" >&2; exit 1; }

S1="$DATA/Lamin B1 - F5_0.5 nM_1_MMStack_Pos0.ome.tif"
S2="$DATA/Lamin B1 - F5_0.5 nM_1_MMStack_Pos0.ome (1).tif"
for f in "$S1" "$S2"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done

OUT=$PWD/result
rm -f "${OUT}_loclist.txt" "$OUT.png" "${OUT}_settings.txt" lamin-b1-settings.txt
esc() { printf '%s' "$1" | sed 's/[&|\\]/\\&/g'; }
sed -e "s|@STACK1@|$(esc "$S1")|" -e "s|@STACK2@|$(esc "$S2")|" -e "s|@BASENAME@|$(esc "$OUT")|" \
    lamin-b1-settings.txt.in > lamin-b1-settings.txt

echo "Running rapidSTORM on 100,000 frames; this takes a few minutes..."
time "$BIN" --config "$PWD/lamin-b1-settings.txt" --AutoTerminate --Run

echo
python3 summarize.py "${OUT}_loclist.txt" expected-summary.txt
