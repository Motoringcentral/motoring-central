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
| Trade advert (upright 1080x1920, 25 s) | not on the site (sent to the owner 4 Dec 2026) | Facebook / Instagram advert for garages, mechanics and car washes; link motoringcentral.co.uk/?src=fb-trade-ad#network | `trade-ad/` |
| The Forecourt (dealer story, 60 s) | not on the site (sent to the owner 27 Nov) | marketing, after the company is registered | `forecourt/` |

Each folder has `script.json` (what is said, the caption, and `b`: the points in each line where the next part of
the slide appears) and `slides.html`. The shared tools are in `common/`:

1. `voice.py DIR` makes one sound file per line. Every line is voiced IN ONE GO (short sentences voiced alone get a
   stray sound on the end). Write numbers and the web address in words in `say`. Say "MOT test" or "MOT station", never "MOT" or "MOTs" on its own (the voice reads those as the word "mot").
2. `check-voice.py DIR` listens to each line with speech recognition and prints where it differs from the script. Extra
   words mean a stray sound. The recogniser is American, so "MOT", "buyers", "enquiries" and "VAT" always show as
   differences: that is the recogniser, not the voice.
3. `render.js DIR` draws the slides and reports anything that does not fit or any missing picture.
4. `compose.py DIR NAME` makes `NAME.mp4` and `NAME.vtt`.
   Upright adverts: `VW=1080 VH=1920 node render.js DIR`, then `VW=1080 VH=1920 LEAD=0.3 GAP=0.5 TAIL=2.2 FADEIN=0 python3 compose.py DIR NAME`
   (starts straight on the message, no fade from black). Without these settings everything is as before (1280x720).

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
Hand car wash pitch (4 Dec 2026): 17 lines, 4 minutes 16 (proof videos on the kiosk slide, picture cw-kiosk-video, the security slide and the closing demo line). Pictures are the pitch PDF's screenshots (pitch/img/cw-*.jpg).
Facts: 10% + VAT only on washes marked Done, examples £10 -> £8.80, £18 -> £15.84, £30 -> £26.40; card fees and payout
costs are paid by us; partners choose Stripe payouts or bank transfer (never say we never see their bank details); no booking fee for drivers; the plans slide (partner app, bundles and memberships, quiet-time offers,
more fleets) is labelled "Plans, not yet built".
