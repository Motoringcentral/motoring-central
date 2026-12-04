# Pitch emails and WhatsApp messages for each trade (4 Dec 2026), for the owner's marketing folder.
#   python3 messages.py OUTDIR    writes OUTDIR/<key>.txt (one file per trade, ready to copy and paste)
# Facts must match the leaflets (leaflets.js), the join pages and the terms: 10% + VAT per job, paid every week
# (Stripe or bank transfer), MOT stations paid the official fee less 5 pounds, dealers from 169 + VAT a month with
# 30 days free, the founding partner offers. Say "signing up now"; never give the launch date. No personal names.
import sys, os
SITE = 'https://motoringcentral.co.uk/'
PAY = 'Paid every week to your bank: automatically through Stripe or by bank transfer, your choice.'
FEE = 'One flat fee of 10% + VAT, only on work you do. No monthly fee, no joining fee, no contract.'
UP = 'Every job is paid up front: the customer pays when they book. No chasing, no bad debts.'
SIGN = ('The Motoring Central\nmotoringcentral.co.uk\nEmail: partners@motoringcentral.co.uk\n'
        'Phone: 020 4542 3325  |  WhatsApp: 07364 144974')
fnd = lambda who: (f'The first 10 {who} we approve become founding partners: a "Founding partner" badge on their '
                   'listing and first place in customers\' results in their area for three months after launch.')
T = [
 dict(key='carwash', hash='car-washes', who='hand car washes', biz='car wash', title='Hand car washes',
      subj='More cars through your bays, paid before they arrive',
      hook='Drivers and business fleets pay on their phone before they arrive, so there is no cash to handle.',
      pts=['You set your own prices for each wash and each size of vehicle. Drivers pay exactly that, with no booking fee.',
           UP, FEE, PAY, 'Business fleets too: company drivers pay at your car wash from their business account.',
           'Proof videos: film each car before and after the wash. The clip is kept with the pass, to protect you against unfair claims and reviews.'],
      eg='On a £20 wash you keep £17.60.', fnd=fnd('hand car washes'), wa='more cars through your bays, paid on the driver\'s phone before they arrive, with no cash to handle'),
 dict(key='mot', hash='mot-station', who='MOT test stations', biz='MOT station', title='MOT test stations',
      subj='Fill your MOT bays: £49.85 paid to you for every car MOT',
      hook='Drivers book and pay for their MOT test online, any time, straight into a free live diary for your bays.',
      pts=['£49.85 paid to you for every car MOT: the official fee of £54.85, less a flat £5.',
           'No monthly fee, no commission, no contract. Free to join.',
           'Booked and paid online, 24/7, even when you are closed.',
           'A free live diary: online MOT tests drop straight into your bays, and your walk-ins go in the same diary.',
           'Your hours, your classes: you choose the days, times and MOT classes you test.', PAY],
      eg='Every station charges the same official fee, so nobody can undercut you.', fnd=fnd('MOT test stations'),
      wafee=' Paid every week.', wa='£49.85 paid to you for every car MOT test, booked and paid online, even when you are closed. No commission and no monthly fee'),
 dict(key='dealer', hash='dealers', who='car and van dealers', biz='dealership', title='Car and van dealers',
      subj='Your stock in front of local buyers: try it free for 30 days',
      # dealers pay a monthly plan after the trial, so never tell them it is "free to join"
      free='Your first 30 days are free: cancel in that time and you pay nothing.', wajoin='Start your 30 days free. Join in about 5 minutes:',
      hook='Your cars and vans in front of local buyers, with the tools to run your forecourt.',
      pts=['30 days free on every plan, with 3 vehicle history checks included. Your free days start when the site opens to buyers.',
           'No commission on the cars you sell.',
           'Buyers message you directly, and every enquiry is saved for you as a lead.',
           'Forecourt tools included: stock book, sales invoices, windscreen cards and your own showroom page.',
           'List a car in minutes: type the registration and the details fill in.',
           'From £169 + VAT a month after your free 30 days, by the number of cars you list. Pay yearly and you pay for 9 months and get 12.'],
      eg='', fnd='The first 30 dealers we approve are founding dealers: on a yearly plan they pay for 8 months and get 12, with 5 free premium adverts a month to start.',
      wafee='', wa='your cars and vans in front of local buyers, 30 days free, no commission on the cars you sell, and forecourt tools included'),
 dict(key='recovery', hash='recovery', who='recovery companies', biz='recovery company', title='Recovery and vehicle transport companies',
      subj='More recovery jobs, at your price, paid before you set off',
      hook='Breakdown, accident and vehicle transport jobs sent straight to your drivers. The customer sees your price, books you and pays before you set off.',
      pts=['You set the prices: your call-out and price per mile for each truck, and a winching extra if you charge one.',
           UP, FEE, PAY, 'Work when you want: one tap to go available, or set your hours, even 24/7.',
           'Cancelled after you set off? You keep your call-out.'],
      eg='On a £150 job you keep £132.', fnd=fnd('recovery companies'),
      wa='breakdown, accident and transport jobs at your own call-out and per-mile prices, paid before you set off'),
 dict(key='evcharge', hash='evcharging', who='mobile EV charging companies', biz='EV charging business', title='Mobile EV charging companies',
      subj='Get paid to rescue stranded EVs, at your prices',
      hook='Out-of-charge rescues and booked top-ups, sent straight to your vans.',
      pts=['You set the prices: your call-out charge, your price per kWh and your price per mile. Customers see your price, not ours.',
           UP, FEE, PAY, 'Work when you want: one tap to go available, or set your hours, even 24/7.',
           'Cancelled after you set off? You keep your call-out.'],
      eg='On a £150 call-out you keep £132.', fnd=fnd('mobile EV charging companies'),
      wa='out-of-charge rescues and booked top-ups for electric cars, at your own prices, paid up front'),
 dict(key='tyres', hash='tyres', who='tyre fitters', biz='tyre business', title='Tyre fitters',
      subj='More tyre jobs, at your prices, paid up front',
      hook='Drivers near you book tyres, fitting and puncture repairs at your own prices, by their exact tyre size. Mobile, at your garage, or both.',
      pts=['You set your own prices for each tyre size, fitting and extras. Customers see them before they book.',
           'Booked by the exact tyre size, filled in from the driver\'s registration, so you know what to bring.',
           UP, FEE, PAY, 'Mobile, at your garage, or both. Open or close your diary whenever you like.'],
      eg='On a £200 tyre job you keep £176. The customer pays our booking fee, never you.', fnd=fnd('tyre fitters'),
      wa='tyre jobs at your own prices, booked by the exact tyre size and paid up front'),
 dict(key='valet', hash='valets', who='valeters', biz='valeting business', title='Valeters',
      subj='A full diary of valets, paid up front',
      hook='Customers book your full valet online. Mobile, at your premises, or both.',
      pts=['You set your own prices for each size of car. Customers see them before they book.',
           UP, FEE, PAY, 'Work when you want: you choose your days and hours, and customers can only book inside them.',
           'Local customers only: you set the area you cover.'],
      eg='On a £99 valet you keep £87.12. The customer pays our booking fee, never you.', fnd=fnd('valeters'),
      wa='full valets booked online at your own prices, paid up front, in the area and hours you choose'),
 dict(key='body', hash='bodyshop', who='body shops and wheel specialists', biz='body shop', title='Body shops and alloy wheel specialists',
      subj='More repairs, no chasing: quote from the customer\'s photos',
      hook='Bodywork quoted from the customer\'s photos, and alloy refurbs booked at your own prices.',
      pts=['You name the price: quote bodywork from the customer\'s photos. Alloy refurbs are booked at your own fixed prices.',
           'Paid up front: the customer pays when they accept your quote or book.', FEE, PAY,
           'Mobile, workshop or both. Insurance-approved repairers welcome.', 'No paying for leads: you only pay our fee on work you do.'],
      eg='On a £400 repair you keep £352. The customer pays our booking fee, never you.', fnd=fnd('body shops and wheel specialists'),
      wa='bodywork and alloy wheel jobs quoted from the customer\'s photos and paid up front, with no paying for leads'),
 dict(key='autoelec', hash='auto-electrician', who='auto electricians and locksmiths', biz='business', title='Auto electricians and vehicle locksmiths',
      subj='More jobs, paid up front: electrics, keys and fobs',
      hook='Electrical faults, starting and charging, keys and fobs. Mobile or at your workshop.',
      pts=['You set the price: quote each job from the customer\'s description. They see your price, not ours.',
           UP, FEE, PAY, 'Work when you want: mobile, workshop or both.', 'No paying for leads: you only pay our fee on work you do.'],
      eg='On a £165 job you keep £145.20. The customer pays our booking fee, never you.', fnd=fnd('auto electricians and locksmiths'),
      wa='electrical, key and fob jobs quoted by you and paid up front, with no paying for leads'),
 dict(key='instructor', hash='instructors', who='driving instructors and schools', biz='driving school', title='Driving instructors and driving schools',
      subj='A full diary of lessons, every one paid up front',
      hook='Learners near you choose you, pick a free time from your live diary, and pay online.',
      pts=['You set your hourly rate, and any discount for block bookings and intensive courses.',
           'Every lesson is paid up front: no chasing learners for money, and no cash in the car.',
           'Late cancellations and no-shows are still paid.', FEE, PAY,
           'The learner pays no booking fee, so your price is the price they see.'],
      eg='On a £40 lesson you keep £35.20.', fnd=fnd('driving instructors and schools'),
      wa='learners booking and paying for lessons online at your hourly rate, with late cancellations and no-shows still paid'),
]
BIZ = dict(key='business', title='Business accounts (firms with vans and cars)')

def trade(t):
    join = f"{SITE}?src=email-{t['key']}#{t['hash']}"; demo = f"{SITE}?src=email-{t['key']}#demo-{t['key']}"
    wjoin = f"{SITE}?src=wa-{t['key']}#{t['hash']}"; wdemo = f"{SITE}?src=wa-{t['key']}#demo-{t['key']}"
    pts = '\n'.join('  - ' + p for p in t['pts'])
    eg = (t['eg'] + '\n\n') if t['eg'] else ''
    return f"""THE MOTORING CENTRAL: MESSAGES FOR {t['title'].upper()}
Copy, paste and change the words in [square brackets]. The links carry a tag, so sign-ups from
emails and from WhatsApp show separately on your admin page ("Came from").
Attach the pitch PDF or the leaflet from this folder to the first email if you like.

==================================================================
1. FIRST EMAIL
==================================================================
Subject: {t['subj']}

Hello [name],

I'm getting in touch from The Motoring Central, a new website where drivers buy, fix, clean and rescue
their vehicles in one place. We're signing up {t['who']} now, area by area, and we'd like [business name]
to be one of the first.

{t['hook']}

What you get:
{pts}

{eg}{t['fnd']}

Joining takes about five minutes, and we check your documents before you go live:
{join}

Would you like to see it first? Ask for a free demo and we'll send you your own link to try it:
{demo}

Kind regards,

{SIGN}

==================================================================
2. FOLLOW-UP EMAIL (about a week later, if no reply)
==================================================================
Subject: Re: {t['subj']}

Hello [name],

Just following up on my email last week. We're still signing up founding {t['who']} in your area.
{t['fnd']}

{t.get('free', "It's free to join and there's no contract.")} You can join here in about five minutes:
{join}

Or try the free demo first:
{demo}

Happy to answer any questions by email, phone or WhatsApp.

Kind regards,

{SIGN}

==================================================================
3. WHATSAPP: FIRST MESSAGE
==================================================================
Hi [name], it's The Motoring Central. We're a new website for drivers, and we're signing up {t['who']} now.
For your {t['biz']}: {t['wa']}.{t.get('wafee', ' 10% + VAT only on work you do, paid every week.')}
{t.get('wajoin', 'Join free in about 5 minutes:')} {wjoin}
Or ask for a free demo first: {wdemo}

==================================================================
4. WHATSAPP: FOLLOW-UP
==================================================================
Hi [name], just checking you saw my message about The Motoring Central. {t['fnd']}
Join here:
{wjoin}
Any questions, just reply here.
"""

def business():
    url = 'https://motoringcentral.co.uk/business.html?src=email-business'; demo = 'https://motoringcentral.co.uk/business.html?demo=1'
    wurl = 'https://motoringcentral.co.uk/business.html?src=wa-business'
    return f"""THE MOTORING CENTRAL: MESSAGES FOR {BIZ['title'].upper()}
These are for firms that run vans or cars (plumbers, builders, delivery firms, fleets). Business accounts
open soon, so these messages invite them to try the demo account and be ready on day one.
Copy, paste and change the words in [square brackets].

==================================================================
1. FIRST EMAIL
==================================================================
Subject: One account for every van: MOT tests, servicing, valets and repairs

Hello [name],

I'm getting in touch from The Motoring Central, a new website where firms book everything their vehicles
need in one place: MOT tests, servicing and repairs, tyres, valets and hand car washes.

With a business account:
  - One account for every vehicle, with a statement each month, ready for your accounts.
  - Your drivers can book for themselves, within the limits you set, and bookings over an amount wait for your approval.
  - Top up a balance or save a company card. Add your PO number and a note to each job.
  - No monthly fee, no booking fee and no minimum spend.

Business accounts open soon. You can see how it works now, with a made-up firm (nothing is saved or charged):
{demo}

More about business accounts:
{url}

The pitch PDF in this folder has the full details. Reply to this email if you'd like us to tell you
as soon as accounts open.

Kind regards,

{SIGN.replace('partners@', 'hello@')}

==================================================================
2. FOLLOW-UP EMAIL (about a week later, if no reply)
==================================================================
Subject: Re: One account for every van

Hello [name],

Just following up on my email last week. If your vans need MOT tests, servicing, tyres or valets, a business
account puts them all in one place, with one monthly statement and no monthly fee.

Try the demo account (a made-up firm, nothing is saved or charged):
{demo}

Kind regards,

{SIGN.replace('partners@', 'hello@')}

==================================================================
3. WHATSAPP
==================================================================
Hi [name], it's The Motoring Central. We're opening business accounts soon: one account for every van, for MOT
tests, servicing, tyres, valets and car washes, with one monthly statement and no monthly fee.
Have a look at the demo: {demo}
More here: {wurl}
"""

if __name__ == '__main__':
    out = sys.argv[1]; os.makedirs(out, exist_ok=True)
    for t in T: open(os.path.join(out, t['key'] + '.txt'), 'w', encoding='utf-8').write(trade(t))
    open(os.path.join(out, 'business.txt'), 'w', encoding='utf-8').write(business())
    print('written', len(T) + 1)
