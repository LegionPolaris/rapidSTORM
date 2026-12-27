#!/usr/bin/env python3
"""Summarise a rapidSTORM localisations file, or compare one with a summary.

  summarize.py result.txt                 print the summary
  summarize.py result.txt expected.txt    compare and exit 1 on mismatch
"""
import hashlib, sys

def summarize(path):
    n = 0; h = hashlib.sha256(); amp = 0.0; last = -1
    with open(path, "rb") as f:
        f.readline()                      # the XML header line
        for line in f:
            n += 1; h.update(line)
            p = line.split()
            last = max(last, int(p[2])); amp += float(p[3])
    return {"localizations": str(n), "last_frame": str(last),
            "mean_amplitude": "%.3f" % (amp / n if n else 0), "sha256_body": h.hexdigest()}

def main():
    got = summarize(sys.argv[1])
    if len(sys.argv) < 3:
        for k, v in got.items(): print(k, v)
        return 0
    want = dict(l.split(None, 1) for l in open(sys.argv[2]) if l.strip() and not l.startswith("#"))
    ok = True
    for k in ("localizations", "last_frame", "mean_amplitude", "sha256_body"):
        same = got[k] == want.get(k, "").strip()
        print("%-16s %-70s %s" % (k, got[k], "OK" if same else "expected " + want.get(k, "?")))
        ok = ok and same
    print("RESULT: " + ("identical to the reference" if ok else "DIFFERS from the reference"))
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main())
