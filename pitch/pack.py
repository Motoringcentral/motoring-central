# The owner's marketing pack: ONE folder, "The-Motoring-Central-Marketing", with a folder for each trade and "01 General".
#   python3 pitch/pack.py OUTDIR EXTRA      makes OUTDIR/The-Motoring-Central-Marketing and OUTDIR/The-Motoring-Central-Marketing.zip
# Everything comes from the repo (leaflets, pitch PDFs, advert pictures and short videos, the site's videos, and the
# emails and WhatsApp messages written by messages.py) except three videos that are not kept in the repo. EXTRA is the
# folder holding them:  carwash.mp4 (the hand car wash pitch, tools/video/carwash),  trade-ad.mp4 (the 25-second upright
# advert, tools/video/trade-ad)  and  imagine.mp4 (the Imagine advert in full HD).
# Build the pack only after the leaflets, PDFs, adverts and videos have been checked: this script copies, it does not check.
import os, shutil, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
OUT, EXTRA = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
NAME = 'The-Motoring-Central-Marketing'; TOP = f'{OUT}/{NAME}'
L = lambda n: f'{HERE}/leaflets/The-Motoring-Central-Leaflet-{n}.pdf'
P = lambda n: f'{HERE}/The-Motoring-Central-{n}.pdf'
V = lambda n: f'{ROOT}/video/{n}.mp4'
TOUR, AD25 = V('intro'), f'{EXTRA}/trade-ad.mp4'
# folder, leaflet, pitch PDF, messages file, "why join" video, advert key (pictures + short video), gets the 25-second advert
TRADES = [
 ('02 Hand car washes',                 'Hand-Car-Washes',                  'Hand-Car-Washes',       'carwash',    f'{EXTRA}/carwash.mp4', None,         True),
 ('03 MOT test stations',               'MOT-Stations',                     'MOT-Stations',          'mot',        V('mot-station'),       'mot',        False),
 ('04 Car and van dealers',             'Car-and-Van-Dealers',              'Car-and-Van-Dealers',   'dealer',     V('dealer'),            'dealer',     False),
 ('05 Recovery companies',              'Recovery-Companies',               'Recovery-Companies',    'recovery',   V('recovery'),          'recovery',   False),
 ('06 Mobile EV charging',              'EV-Charging-Companies',            'EV-Charging-Companies', 'evcharge',   V('ev-charging'),       'evcharge',   False),
 ('07 Tyre fitters',                    'Tyre-Fitters',                     'Mobile-Tyre-Fitters',   'tyres',      None,                   None,         True),
 ('08 Valeters',                        'Valeters',                         None,                    'valet',      None,                   'valet',      False),
 ('09 Body shops and alloy wheels',     'Body-Shops-and-Alloy-Wheels',      None,                    'body',       None,                   'body',       False),
 ('10 Auto electricians and locksmiths','Auto-Electricians-and-Locksmiths', None,                    'autoelec',   None,                   'autoelec',   False),
 ('11 Driving instructors',             'Driving-Instructors',              None,                    'instructor', V('instructors'),       'instructor', False),
 ('12 Business accounts (fleets)',      None,                               'Business-Accounts',     'business',   None,                   None,         False),
]
README = '''THE MOTORING CENTRAL: MARKETING PACK
Checked and re-made on 4 December 2026. This replaces every earlier pack: please delete the old folders first.

This is ONE folder. Inside it is a folder for each trade, and this General folder.

IN EACH TRADE FOLDER (where we have them)
  - Video - for customers - tour of the site     The same short tour in every folder, for now.
  - Video - for partners - why join              The full explanation for that trade (2 to 4 minutes).
  - Video - for partners - short advert          About 20 seconds, upright, for Facebook and Instagram.
  - Social media pictures                        A square one for the feed, an upright one for Stories and Reels.
  - Pitch PDF - print or attach                  The full proposal, to print or attach to an email.
  - Leaflet - print A4                           One A4 page with a QR code to the join page. Print at 71% to fit A5.
  - Emails and WhatsApp messages                 A first email, a follow-up and two WhatsApp messages, ready to copy.

WHAT EACH FOLDER HAS
{table}

IN THIS GENERAL FOLDER
  - Video - for customers - tour of the site.
  - Video - for businesses - 25s advert (upright): tyres, valeting, car washes and bodywork in one advert.
  - Video - Imagine advert (full HD upright).
  - Leaflets - all trades (print): all ten leaflets in one file, for printing a batch.
  - Pitch - partner proposals: five proposals in one file.
  - Advert pack: the wording for each advert, the links, and a test plan with a budget.

COUNTING SIGN-UPS
Every link and QR code carries a tag, so each application shows where it came from on your admin page ("Came from"):
  leaflet-...   from a printed leaflet         pdf-...    from a pitch PDF
  email-...     from an email                  wa-...     from WhatsApp
  fb-...        from a Facebook / Instagram advert
Link for the 25-second business advert:  https://motoringcentral.co.uk/?src=fb-trade-ad#network

GOOD TO KNOW
  - Customers cannot book yet. The customer tour shows how booking will work; use it to show a business what its
    customers will see. Adverts aimed at drivers should wait until booking opens.
  - Mechanics and garages cannot sign up yet (their join pages say "Opening soon"), so there is no mechanics folder.
    Garages that do MOT tests can join as MOT test stations.
  - Adverts and messages say "signing up now". They never give a launch date.
  - The hand car wash pitch PDF has a QR code to a live demo. That demo link works until 2 February 2027.
'''
def put(src, folder, name):
    if not os.path.isfile(src): raise SystemExit('MISSING: ' + src)
    os.makedirs(f'{TOP}/{folder}', exist_ok=True); shutil.copyfile(src, f'{TOP}/{folder}/{name}')
if os.path.isdir(TOP): shutil.rmtree(TOP)
msgs = f'{OUT}/.messages'; os.makedirs(msgs, exist_ok=True)
subprocess.run([sys.executable, f'{HERE}/messages.py', msgs], check=True, stdout=subprocess.DEVNULL)
rows = []
for folder, leaflet, pitch, msg, why, key, ad25 in TRADES:
    has = ['customer tour']; put(TOUR, folder, 'Video - for customers - tour of the site.mp4')
    if why: put(why, folder, 'Video - for partners - why join.mp4'); has.append('why join video')
    if key:
        put(f'{HERE}/adverts/{key}-short.mp4', folder, 'Video - for partners - short advert (upright).mp4')
        put(f'{HERE}/adverts/{key}-square.jpg', folder + '/Social media pictures', 'Square - Facebook and Instagram feed.jpg')
        put(f'{HERE}/adverts/{key}-story.jpg', folder + '/Social media pictures', 'Upright - Stories and Reels.jpg'); has += ['short advert', 'pictures']
    if ad25: put(AD25, folder, 'Video - for partners - 25s advert (upright).mp4'); has.append('25s advert')
    if pitch: put(P(pitch), folder, 'Pitch PDF - print or attach.pdf'); has.append('pitch PDF')
    if leaflet: put(L(leaflet), folder, 'Leaflet - print A4.pdf'); has.append('leaflet')
    put(f'{msgs}/{msg}.txt', folder, 'Emails and WhatsApp messages.txt'); has.append('messages')
    rows.append(f'  {folder:<38}' + ', '.join(has))
G = '01 General'
put(TOUR, G, 'Video - for customers - tour of the site.mp4'); put(AD25, G, 'Video - for businesses - 25s advert (upright).mp4')
put(f'{EXTRA}/imagine.mp4', G, 'Video - Imagine advert (full HD upright).mp4')
put(f'{HERE}/leaflets/The-Motoring-Central-Leaflets-All-Trades.pdf', G, 'Leaflets - all trades (print).pdf')
put(P('Partner-Proposals'), G, 'Pitch - partner proposals, 5 trades in one.pdf')
put(f'{HERE}/adverts/The-Motoring-Central-Advert-Pack.pdf', G, 'Advert pack - wording, links and test plan.pdf')
open(f'{TOP}/{G}/READ ME FIRST.txt', 'w', encoding='utf-8', newline='\r\n').write(README.format(table='\n'.join(rows)))
shutil.rmtree(msgs)
z = f'{OUT}/{NAME}.zip'
if os.path.exists(z): os.remove(z)
subprocess.run(['zip', '-q', '-r', '-0', z, NAME], cwd=OUT, check=True)   # -0: videos, PDFs and pictures are already packed small
n = sum(len(f) for _, _, f in os.walk(TOP)); print('folders', len(TRADES) + 1, 'files', n, 'zip', os.path.getsize(z) // (1024 * 1024), 'MB')
