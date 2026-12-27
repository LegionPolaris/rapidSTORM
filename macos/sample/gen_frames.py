import math, random, struct, sys
out = sys.argv[1]; W = H = 64; N = 30
random.seed(1)
# 12 fixed emitter positions (in pixels), each on in ~40% of frames
emitters = [(random.uniform(8, 56), random.uniform(8, 56)) for _ in range(12)]
sigma = 1.3  # px, ~ 130 nm PSF std at 100 nm pixels
for f in range(N):
    img = [[0.0]*W for _ in range(H)]
    for (ex, ey) in emitters:
        if random.random() > 0.4: continue
        amp = random.uniform(600, 1200)  # photons
        for y in range(max(0,int(ey)-5), min(H,int(ey)+6)):
            for x in range(max(0,int(ex)-5), min(W,int(ex)+6)):
                img[y][x] += amp/(2*math.pi*sigma*sigma)*math.exp(-((x-ex)**2+(y-ey)**2)/(2*sigma*sigma))
    data = bytearray()
    for y in range(H):
        for x in range(W):
            lam = img[y][x] + 20.0  # background 20 photons
            # gaussian approx to poisson noise, 2.5 counts/photon, 100 offset
            v = int(100 + 2.5*max(0.0, random.gauss(lam, math.sqrt(lam))))
            data += struct.pack('>H', min(65535, v))
    with open(f"{out}/frame_{f:03d}.pgm", "wb") as fh:
        fh.write(b"P5\n%d %d\n65535\n" % (W, H)); fh.write(data)
print("frames written:", N)
