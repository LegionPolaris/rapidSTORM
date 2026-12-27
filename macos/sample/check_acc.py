import random, math, sys
random.seed(1)
emitters = [(random.uniform(8, 56), random.uniform(8, 56)) for _ in range(12)]  # same as generator
locs = []
for line in open(sys.argv[1]):
    if line.startswith('#'): continue
    p = line.split()
    locs.append((float(p[0])/100.0, float(p[1])/100.0, int(float(p[2])), float(p[3])))  # x px, y px, frame, amplitude
d = []
for x, y, f, a in locs:
    d.append(min(math.hypot(x-ex, y-ey) for ex, ey in emitters))
d.sort()
n = len(d)
print(f"localizations: {n}")
print(f"nearest-emitter distance (px): median {d[n//2]:.3f}, 90th pct {d[int(n*0.9)]:.3f}, max {d[-1]:.3f}")
print(f"within 0.5 px of a true emitter: {sum(1 for v in d if v < 0.5)}/{n}")
print(f"frames covered: {len(set(f for _,_,f,_ in locs))}/30; amplitude range {min(a for *_,a in locs):.0f}..{max(a for *_,a in locs):.0f} counts")
