#!/bin/sh
# Run rapidSTORM on the synthetic test stack and compare with the simulated truth.
#   ./run-sample.sh [path/to/rapidSTORM.app]
set -e
cd "$(dirname "$0")"
APP=${1:-/Applications/rapidSTORM.app}
BIN="$APP/Contents/MacOS/rapidstorm"
if [ ! -x "$BIN" ]; then
    echo "rapidSTORM.app not found at $APP (pass its path as the first argument)" >&2
    exit 1
fi

rm -f result_loclist.txt result.png result_settings.txt
"$BIN" --InputFile "$PWD/stack.tif" --PixelSizeInNM 100,100 --Basename "$PWD/result" \
    --ChooseTransmission Table --ChooseTransmission Image --ChooseTransmission Count \
    --AutoTerminate --Run

echo
echo "Wrote result_loclist.txt (localisations) and result.png (rendered image)."
python3 check_acc.py result_loclist.txt
echo "Expected: 146 localisations, median error about 0.10 px, 140 or more within 0.5 px."
