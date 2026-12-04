# python3 reslide.py NAME SLIDES [SRC.mp4 [OUT.mp4]] : puts newly drawn slides into a finished video without re-making the rest.
# For when only some slides need changing and the screen pictures of the others are not to hand (they are not kept in
# the repo). SLIDES is a list like 0,3,5 (0 is the opening). Steps:
#   1. change those slides in ../NAME/slides.html, and put the screen pictures THEY use beside it
#   2. node render.js ../NAME 0,3,5        draws only those slides: ../NAME/f_<slide>_<build>.png
#   3. python3 reslide.py NAME 0,3,5       reads video/NAME.mp4 and video/NAME.vtt, writes video/NAME.mp4
#                                          (and video/NAME-poster.jpg when the opening is one of the slides)
# The timing is read from the captions and script.json, so every slide lasts exactly as long as before. The sound is
# copied untouched. Frames of slides that are not listed are the old video's own frames, passed straight through; a
# cross-fade between a new slide and an old one uses a still of the old slide taken from the old video.
# SRC is the video to read (default video/NAME.mp4); give the last committed copy when changing a video a second time,
# so it is only ever re-packed once. Then bump ?v= on the video (and poster) in index.html.
import json, math, os, re, subprocess, sys, numpy as np
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.abspath(HERE + '/../../..')
NAME = sys.argv[1]; R = sorted({int(x) for x in sys.argv[2].split(',')}); D = f'{HERE}/../{NAME}'
SITE = f'{ROOT}/video/{NAME}.mp4'; SRC = sys.argv[3] if len(sys.argv) > 3 else SITE; OUT = sys.argv[4] if len(sys.argv) > 4 else SITE
FPS, W, H, TAIL = 25, 1280, 720, 2.6
ZNEW = (0.04, 0.5, 0.5)                                            # the opening's slow zoom now: 4% towards the middle
ZOLD = tuple(float(x) for x in os.environ.get('ZOLD', '0.07,0.5,0.42').split(','))   # ... and as the old video was made
sec = lambda h, m, s: int(h) * 3600 + int(m) * 60 + float(s)
cues = [(sec(*m.group(1, 2, 3)), sec(*m.group(4, 5, 6))) for m in re.finditer(r'(\d+):(\d+):(\d+\.\d+) --> (\d+):(\d+):(\d+\.\d+)', open(f'{ROOT}/video/{NAME}.vtt').read())]
starts = [a for a, b in cues]; durs = [b - a for a, b in cues]; script = json.load(open(D + '/script.json'))
assert len(script) == len(cues), 'captions and script.json do not have the same number of lines'
total = starts[-1] + durs[-1] + TAIL; ban_end = starts[1] + 0.05
ev = [(0.0, 0, 0, 0.0)]                                            # (time, slide, build, fade seconds): the same list compose.py makes
for i, (s, d) in enumerate(zip(starts, durs)):
    if i > 0: ev.append((s - 0.45, i, 0, 0.5))
    for j, f in enumerate(script[i].get('b', [])): ev.append((s + f * d, i, j + 1, 0.35))
ev.sort()
nfr = int(subprocess.check_output(['ffprobe', '-v', 'error', '-select_streams', 'v:0', '-count_packets', '-show_entries', 'stream=nb_read_packets', '-of', 'csv=p=0', SRC]).split()[0])
# which frames are re-made: every frame of a listed slide, and every cross-fade into or out of one (with a frame to spare each side)
touch = np.zeros(nfr, dtype=bool)
evi = np.zeros(nfr, dtype=int); k = 0
for f in range(nfr):
    while k + 1 < len(ev) and ev[k + 1][0] <= f / FPS: k += 1
    evi[f] = k; touch[f] = ev[k][1] in R
stills = {}                                                        # (slide, 'before' | 'after') -> frame number in the old video
for k, (te, i, j, fd) in enumerate(ev):
    if k == 0 or j != 0: continue
    pi = ev[k - 1][1]
    if (i in R) == (pi in R): continue
    f0, f1 = max(0, math.floor(te * FPS) - 1), min(nfr - 1, math.ceil((te + fd) * FPS) + 1)
    touch[f0:f1 + 1] = True
    if pi not in R:                                                # old slide fading out: its last build, taken just before
        stills[(pi, 'before')] = f0 - 1
        last = max(t for t, a, b, c in ev if a == pi); lastfd = [c for t, a, b, c in ev if a == pi and t == last][0]
        if last + lastfd > (f0 - 1) / FPS and pi != 0: print('WARNING: slide', pi, 'is still changing when slide', i, 'fades in')
    else:                                                          # old slide fading in: its first build, taken just after
        stills[(i, 'after')] = f1 + 1
        nxt = [t for t, a, b, c in ev if a == i and b > 0]
        if nxt and min(nxt) < (f1 + 1) / FPS: print('WARNING: slide', i, 'changes before it has finished fading in')
# first pass: fetch the stills of the old slides
want = {f: key for key, f in stills.items()}; got = {}
if want:
    dec = subprocess.Popen(['ffmpeg', '-loglevel', 'error', '-i', SRC, '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], stdout=subprocess.PIPE)
    for f in range(max(want) + 1):
        b = dec.stdout.read(W * H * 3)
        if f in want: got[want[f]] = Image.frombytes('RGB', (W, H), b)
    dec.kill(); dec.wait()
cache = {}
def new(i, j):
    if (i, j) not in cache: cache[(i, j)] = Image.open(f'{D}/f_{i}_{j}.png').convert('RGB'); assert cache[(i, j)].size == (W, H)
    return cache[(i, j)]
def zoomed(im, z, fx, fy):
    w, h = W / z, H / z; x, y = (W - w) * fx, (H - h) * fy
    return np.asarray(im.resize((W, H), Image.BICUBIC, box=(x, y, x + w, y + h)), dtype=np.float32)
farr = {}
def flat(im, key):
    if key not in farr:
        if len(farr) > 8: farr.clear()
        farr[key] = np.asarray(im, dtype=np.float32)
    return farr[key]
def pic(i, j, tt, role):
    """slide i at build j, as a picture, at time tt"""
    zt = lambda Z, t: 1.0 + Z[0] * min(1, t / ban_end)
    if i in R:
        return zoomed(new(i, j), zt(ZNEW, tt), ZNEW[1], ZNEW[2]) if i == 0 else flat(new(i, j), (i, j))
    key = (i, 'before' if role == 'prev' else 'after'); im = got[key]
    if i == 0:                                                     # the old opening is still zooming as it fades out: carry the zoom on
        return zoomed(im, zt(ZOLD, tt) / zt(ZOLD, stills[key] / FPS), ZOLD[1], ZOLD[2])
    return flat(im, key)
smooth = lambda a: a * a * (3 - 2 * a)
dec = subprocess.Popen(['ffmpeg', '-loglevel', 'error', '-i', SRC, '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], stdout=subprocess.PIPE)
tmp = OUT + '.new.mp4'
enc = subprocess.Popen(['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{W}x{H}', '-r', str(FPS), '-i', '-', '-i', SRC, '-map', '0:v', '-map', '1:a',
                        '-c:v', 'libx264', '-preset', 'slow', '-crf', '21', '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-g', '50', '-c:a', 'copy', '-movflags', '+faststart', tmp], stdin=subprocess.PIPE)
made = 0
for f in range(nfr):
    old = dec.stdout.read(W * H * 3)
    if len(old) < W * H * 3: raise SystemExit(f'the old video ended early, at frame {f}')
    if not touch[f]: enc.stdin.write(old); continue
    tt = f / FPS; k = evi[f]; te, i, j, fd = ev[k]
    a = 1.0 if fd == 0 else min(1.0, (tt - te) / fd)
    if i not in R and not (a < 1.0 and k > 0 and ev[k - 1][1] in R):
        # an old slide in the spare frames: just before it fades out to a new slide, or just after it has faded in from one
        leaving = k + 1 < len(ev) and ev[k + 1][2] == 0 and ev[k + 1][1] in R and (i, 'before') in stills and f >= stills[(i, 'before')]
        fr = pic(i, j, tt, 'prev' if leaving else 'cur')
    elif a < 1.0 and k > 0:
        pi, pj = ev[k - 1][1], ev[k - 1][2]; a = smooth(a)
        fr = pic(pi, pj, tt, 'prev') * (1 - a) + pic(i, j, tt, 'cur') * a
    else: fr = pic(i, j, tt, 'cur')
    if tt < 0.5: fr = fr * (tt / 0.5)
    if tt > total - 0.5: fr = fr * max(0, (total - tt) / 0.5)
    enc.stdin.write(np.clip(fr, 0, 255).astype(np.uint8).tobytes()); made += 1
enc.stdin.close(); enc.wait(); dec.wait()
os.replace(tmp, OUT)
if 0 in R and OUT == SITE:
    nb = len(script[0].get('b', [])); new(0, nb).save(f'{ROOT}/video/{NAME}-poster.jpg', quality=88, optimize=True)
print(NAME, 'slides', R, ':', made, 'of', nfr, 'frames re-made;', os.path.getsize(OUT) // 1024, 'KB')
