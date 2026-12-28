#!/bin/bash
# Sample the engine while it localizes: where does the time go?
#
#   profile.sh BENCH-SETTINGS.txt STACK.tif [SECONDS] [OUTDIR]
#
# BENCH-SETTINGS.txt is the file rapidstorm-bench writes next to its outputs
# (frames and CPU count already applied). The job starts through
# rapidstorm-batch, is sampled with `sample` for SECONDS (default 20) once it
# has had WAIT s (default 10) to get going, and the heaviest call stacks are printed; the
# full sample report lands in OUTDIR/sample.txt.
set -euo pipefail
settings=$1; stack=$2; seconds=${3:-20}; outdir=${4:-$(mktemp -d /tmp/rapidstorm-profile.XXXX)}
here=$(cd "$(dirname "$0")" && pwd)
engine=${RAPIDSTORM_ENGINE:-$here/../../build/out/rapidSTORM.app/Contents/MacOS/rapidstorm}
batch=${RAPIDSTORM_BATCH:-$here/../rapidstorm-batch}
mkdir -p "$outdir"
RAPIDSTORM_ENGINE=$engine "$batch" -j 1 -o "$outdir" "$settings" "$stack" > "$outdir/batch.log" 2>&1 &
driver=$!
sleep "${WAIT:-10}"
pid=$(pgrep -n -f 'rapidstorm-bin' || true)
if [ -z "$pid" ]; then echo "engine not running (see $outdir/batch.log)"; exit 1; fi
sample "$pid" "$seconds" -mayDie -file "$outdir/sample.txt" > /dev/null
wait $driver || true
echo "== heaviest leaf frames (self samples) =="
# The "Sort by top of stack" section lists leaf frames with their sample counts.
awk '/Sort by top of stack/{p=1;next} /Binary Images/{p=0} p' "$outdir/sample.txt" | head -40
echo
echo "full report: $outdir/sample.txt"
