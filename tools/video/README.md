# The site's videos

All six videos were re-made or re-checked on 22 Nov 2026 in one style: slides drawn in a browser, real pictures of the
site, the same British female voice (Kokoro `bf_emma`, en-gb), captions from the script.

| Video | File | Shown | Folder |
|---|---|---|---|
| Customer tour | `video/intro.mp4` | "Watch how it works" on the home page | `intro/` |
| Dealers | `video/dealer.mp4` | step 2 of the dealer join page | `dealer/` |
| MOT test stations | `video/mot-station.mp4` | in the MOT station application | `mot-station/` |
| Mobile EV charging | `video/ev-charging.mp4` | step 2 of the EV join page | `ev-charging/` |
| Recovery | `video/recovery.mp4` | step 2 of the recovery join page | `recovery/` (its own older copies of the scripts) |
| Driving instructors | `video/instructors.mp4` | step 2 of the instructor join page | `instructors/` |
| Hand car washes (pitch, 4 min) | not on the site (sent to the owner 4 Dec 2026) | sales pitch for car washes | `carwash/` |
| Trade advert (upright 1080x1920, 25 s) | not on the site (sent to the owner 4 Dec 2026) | Facebook / Instagram advert for tyre fitters, valeters, hand car washes and body shops ("Signing up now"; never garages or mechanics while they cannot join); link motoringcentral.co.uk/?src=fb-trade-ad#network | `trade-ad/` |
| The Forecourt (dealer story, 60 s) | not on the site (sent to the owner 27 Nov) | marketing, after the company is registered | `forecourt/` |

Each folder has `script.json` (what is said, the caption, and `b`: the points in each line where the next part of
the slide appears) and `slides.html`. The shared tools are in `common/`:

1. `voice.py DIR` makes one sound file per line. Every line is voiced IN ONE GO (short sentences voiced alone get a
   stray sound on the end). Write numbers and the web address in words in `say`. Say "MOT test" or "MOT station", never "MOT" or "MOTs" on its own (the voice reads those as the word "mot").
2. `check-voice.py DIR` listens to each line with speech recognition and prints where it differs from the script. Extra
   words mean a stray sound. The recogniser is American, so "MOT", "buyers", "enquiries" and "VAT" always show as
   differences: that is the recogniser, not the voice.
3. `render.js DIR` draws the slides and reports anything that does not fit or any missing picture. `render.js DIR 0,3,5` draws only
   those slides (0 is the opening).
4. `compose.py DIR NAME` makes `NAME.mp4` and `NAME.vtt`.
   Upright adverts: `VW=1080 VH=1920 node render.js DIR`, then `VW=1080 VH=1920 LEAD=0.3 GAP=0.5 TAIL=2.2 FADEIN=0 python3 compose.py DIR NAME`
   (starts straight on the message, no fade from black). Without these settings everything is as before (1280x720).
5. `reslide.py NAME 0,3,5 [SRC [OUT]]` puts newly drawn slides into a finished video without re-making the rest: the
   timing comes from the captions, the sound is copied untouched, and every other frame is the old video's own. Use it
   when only some slides change, because the screen pictures of the others are not kept. When a video is changed a
   second time before it is published, give the last committed copy as SRC so it is only re-packed once.

Picture rules (4 Dec 2026, after the owner found cut-off pictures in the leaflets). They apply to every video:
- The opening slide shows the trade's banner WHOLE, with the title under it (class `open` in `common/slides.css`; the
  instructors' upright poster uses `pf`, poster on the right, title on the left). Nothing may be laid over the banner
  and no sign, word or number plate may be cut by an edge. The opening zooms in by only 4% towards the middle, and
  `render.js` reports an opening picture or title that is closer than 30px to the edge.
- A screen picture may show part of a long page, but it must END ON A WHOLE ROW: never through a line of words, a
  field, a button or a card. No stray lines across the top. No test names (a reviewer is "Sam", not "Test").
- On 4 Dec the five partner videos got the new opening and 17 screen pictures in five videos were tidied this way
  (customer tour slides 1, 4, 6, 7, 8; dealer 1, 2, 4, 5; recovery 6; EV charging 1; instructors 2, 3, 4, 5, 9), using
  `reslide.py` on pictures lifted from the videos themselves. Length, captions and sound are unchanged.
- The Forecourt story video (not on the site, not in the marketing pack) still has the old opening, with the title
  laid over the picture (class `front`). Give it the new opening before it is used.
- `script.json` must have exactly one `b` point per build step on its slide (the customer tour's line 8 and
  recovery's line 10 had one too many after a bullet was removed; corrected). Recovery's `script.json` now carries `b`
  like the others (its own `compose.py` still has the same table).

Not kept in the repo: the screen pictures (taken from the preview site with the test accounts, test names swapped
for sample names), the fonts, the voice model and the speech recogniser. To change a video, ask Claude.

Facts every video must match: partners pay 10% + VAT per job and nothing monthly; customers pay a 9.99 booking fee
(not on MOTs or driving lessons); MOT stations are paid the official fee less a flat 5 pounds (49.85 for a car);
dealers pay a monthly plan from 169 + VAT with 30 days free and no commission; payouts are weekly; an EV charging job is the
company's call-out + its price per kWh x the kWh the customer chooses + its price per mile outside its area.
Dealer video re-made 27 Nov 2026: the stock feed updates every night, every advert shows the full MOT history from the
DVSA (picture d9: an advert's MOT box), and a new slide on the trade section (picture d10: the dealer demo's trade page;
5 free trade listings a month). 11 lines, 1 minute 53.
The Forecourt (27 Nov): the 60-second cut of the dealer story, told by the same voice in the third person, labelled
"An illustrative story" at the start and "Illustrative story. Not a real dealer. Results vary." at the end. Picture d11 is
the test dealer's message card with the test names swapped for the story's (picture only).
Hand car wash pitch (4 Dec 2026): 17 lines, 4 minutes 16; the sample pass is labelled "Example pass" (proof videos on the kiosk slide, picture cw-kiosk-video, the security slide and the closing demo line). Pictures are the pitch PDF's screenshots (pitch/img/cw-*.jpg).
Facts: 10% + VAT only on washes marked Done, examples £10 -> £8.80, £18 -> £15.84, £30 -> £26.40; card fees and payout
costs are paid by us; partners choose Stripe payouts or bank transfer (never say we never see their bank details); no booking fee for drivers; the plans slide (partner app, bundles and memberships, quiet-time offers,
more fleets) is labelled "Plans, not yet built".
