// proposal for businesses that run vans or cars: the business account (a customer pitch, not a partner pitch,
// so it is NOT in build.js NAMES and not in the combined partner proposals PDF). Build: node business-accounts.js
module.exports=function(K){const T=4,F='A proposal for businesses with vans and cars · The Motoring Central',tag='Business accounts';
const URL='https://motoringcentral.co.uk/business.html?src=pdf-business';
const p1=`<section class="page c2"><div class="cover">
 <div class="brand"><div class="lg">${K.LOGO}</div><div><b>The Motoring Central</b><small>Buy. Fix. Clean. Rescue.</small></div></div>
 <p class="kick">A proposal for businesses with vans and cars</p>
 <h1>One account for every van.<br><em>Wherever the work takes it.</em></h1>
 <p class="lead">Book and pay for MOTs, servicing and repairs, valets, tyres, bodywork, recovery and more for your whole fleet from one business account. Your drivers book, you set the limits, and you get one statement a month.</p></div>
 <div class="stats"><div class="stat"><b>1 account</b><span>for every vehicle, every driver and every partner on our network</span></div><div class="stat"><b>£0</b><span>to open, £0 a month and no booking fee. You pay the price of the job</span></div><div class="stat"><b>You set the limits</b><span>who can book, which vehicles, and how much each person can spend</span></div></div>
 <div class="two"><div><p class="kick">Who we are</p><h2>One place for everything a vehicle needs</h2>
 <p>The Motoring Central is a new UK website where drivers and businesses book checked local motor traders in one place: MOT stations, valeters, alloy wheel and bodywork repairers, recovery firms and more.</p>
 <p>Every partner is checked before they join: trade insurance, public liability insurance and photo ID. You see the price before you book.</p></div>
 <div><p class="kick">Why a business account</p><h2>Built for firms, not one driver</h2>
 <p>A plumber with three vans and a courier firm with sixty have the same problem: vehicles in different places, drivers who need things booked, and an office that has to keep track of the money.</p>
 <p>The business account puts all of it in one place, with the controls a business needs and a record of who booked what.</p></div></div>
 <div class="two" style="margin-top:5mm;align-items:start"><div class="card sky"><h3>An account that travels with your vans</h3><p>A garage account works at that garage. Ours works with every partner on our network. We are starting in London and Kent and adding partners area by area, with the aim of covering the whole of the UK. As the network grows, the same account, the same login and the same statement work wherever your vehicle is that day.</p></div><div>${K.shot('business-c','The account on our preview site, with a sample firm: balance, a booking to approve, MOT and tax reminders.')}</div></div>
 ${K.foot(F,1,T)}</section>`;
const row=(a,b,c)=>`<tr><td><b>${a}</b></td><td>${b}</td><td>${c}</td></tr>`;
const p2=`<section class="page t4">${K.head(tag)}
 <p class="kick">Why choose us</p><h2>A garage account, or a Motoring Central business account?</h2>
 <p>An account with your local garage is useful, and many firms will keep one. Here is what a business account with us adds.</p>
 <table><tr><th style="width:23%"></th><th style="width:34%">An account with one garage</th><th>A Motoring Central business account</th></tr>
 ${row('Where it works','At that garage, or that group\'s branches','With every checked partner on our network, on one account. It goes with your vans as the network grows across the UK')}
 ${row('Booking','Usually by phone, in opening hours','Online at any time, by you or by your drivers, from a phone')}
 ${row('The price','Agreed job by job','Shown before you book, worked out from the partner\'s own rates')}
 ${row('Paying','On credit, with invoices to check and pay','From your prepaid balance or a company card. The money is only taken when the job is marked done')}
 ${row('Who can book','Anyone who quotes the account','A login for each person, with a role, a monthly limit, and approval needed over an amount you choose')}
 ${row('Which vehicles','Any vehicle can be put on the account','Only the vehicles on your fleet list, so company money is spent on company vehicles')}
 ${row('Paperwork','A statement from each supplier','One statement a month for every job: registration, date, partner and your PO number')}
 ${row('If a phone is lost or a driver leaves','Phone the garage and ask them to stop','Pause all new bookings in one tap. We also pause the account and tell you if bookings look unusual')}</table>
 <div class="two" style="margin-top:2mm"><div class="card yel"><h3>No credit, on purpose</h3><p>You pay before the work, from a balance you control. There is no credit application, no credit limit to manage and no bill at the end of the month that nobody expected.</p></div>
 <div class="card"><h3>What you can book today</h3><p>Everything on the site: MOTs, repairs, servicing, valets, alloys, bodywork, tyres, auto electrics, recovery and EV charging. Repairs are quoted first.</p></div></div>
 <div class="card navy" style="margin-top:4mm"><h3>Every pound is on record</h3><p>Every booking, top up, team change and setting change is logged with who did it. The money record can only be added to, never changed, and it is checked for tampering.</p></div>
 ${K.foot(F,2,T)}</section>`;
const card=(h,p)=>`<div class="card"><h3>${h}</h3><p>${p}</p></div>`;
const p3=`<section class="page t1">${K.head(tag)}
 <p class="kick">What you get</p><h2>Everything on the account</h2>
 <div class="three" style="margin-bottom:5mm">
 ${card('Pay first, never on credit','Top up a prepaid balance by bank transfer. When you book, the price is set aside. It is only taken when the partner marks the job done.')}
 ${card('Company card on file','Prefer a card? Save a company card and each booking is charged when it is made. We never see or store the card number.')}
 ${card('Your team, your rules','Give drivers and office staff their own logins: owner, admin, booker or viewer. The viewer role suits your accounts office.')}
 ${card('Spending limits','Set a monthly limit for each person and a cap for the whole account. Make bookings over an amount wait for approval.')}
 ${card('Your fleet list','Add your vehicles once, or paste a list of registrations. Only vehicles on the list can be booked.')}
 ${card('Repeat valets','Weekly, fortnightly or monthly valets at your yard, booked automatically a week ahead. Several vans in one visit.')}
 ${card('No double bookings','The same vehicle cannot be booked twice for the same service on the same day, even if two people try.')}
 ${card('Free cancellation','Cancel up to the day before and the money comes straight back to your balance, or your card is refunded.')}
 ${card('One statement a month','Every job with its registration, date, partner and your PO number. Print it or download it for your accounts.')}</div>
 <div class="two"><div><p class="kick">What it costs</p><h2>Simple and clear</h2>
 <table><tr><th>Charge</th><th class="n">Price</th></tr>
 <tr><td>Opening the account</td><td class="n">£0</td></tr><tr><td>Monthly fee</td><td class="n">£0</td></tr>
 <tr><td>Extra logins for your team</td><td class="n">£0</td></tr>
 <tr class="hl"><td>Booking fee</td><td class="n">£0</td></tr>
 <tr><td>Valets, recovery and more</td><td class="n">The partner's price</td></tr>
 <tr><td>Repairs and bodywork</td><td class="n">Their fixed quote</td></tr>
 <tr><td>MOT</td><td class="n">Official maximum fee</td></tr></table>
 <p class="note">You pay the partner's own price, shown before you book, with nothing added on top. MOTs are charged at the official maximum fee for the class of vehicle. Prices include VAT where it applies. MOT test fees are outside the scope of VAT.</p></div>
 <div><p class="kick">How the money works</p><h2>Set aside, then taken</h2>
 <div class="steps"><div class="step"><p><b>Top up.</b> Bank transfer with the reference we give you, from £50 to £10,000 at a time. No card fees.</p></div>
 <div class="step"><p><b>Book.</b> The price is set aside from your balance straight away, so you always know what is left.</p></div>
 <div class="step"><p><b>Job done.</b> The money is taken only when the partner marks the job done.</p></div>
 <div class="step"><p><b>Cancelled?</b> It comes straight back to your balance.</p></div></div></div></div>
 ${K.foot(F,3,T)}</section>`;
const p4=`<section class="page t3">${K.head(tag)}
 <p class="kick">How it works</p><h2>From opening the account to the first job</h2>
 <div class="steps" style="margin-bottom:5mm">
 <div class="step"><p><b>Apply online in a few minutes.</b> Tell us about the business: limited company, sole trader, partnership or charity.</p></div>
 <div class="step"><p><b>We check the business,</b> usually within one working day. While you wait you can add your vehicles and invite your team.</p></div>
 <div class="step"><p><b>Add your vehicles.</b> Type each registration or paste a list. This is your fleet list.</p></div>
 <div class="step"><p><b>Invite your team.</b> Each person gets their own login and the role and limit you choose.</p></div>
 <div class="step"><p><b>Top up your balance or save a company card, then book.</b> Choose the vehicle, the service and the postcode. You see the partners, their prices, or their quotes.</p></div>
 <div class="step"><p><b>The job is done</b> at your yard or at the partner's premises. You can add your PO number and a note for the partner.</p></div>
 <div class="step"><p><b>Your statement</b> lists every job for the month, ready for your accounts.</p></div></div>
 <div class="two"><div><p class="kick">Try it first</p><h2>A sample account you can use now</h2>
 <p>Our demo runs the real account on a made-up firm. Book a valet, accept a repair quote, approve a booking and read the statement. Nothing is saved or charged.</p>
 <p><b>motoringcentral.co.uk/business.html?demo=1</b></p>
 <p class="kick" style="margin-top:4mm">What you need to apply</p><ul class="tick"><li>Your business name and address</li><li>Your company number, if you are a limited company</li><li>The registrations of your vehicles</li></ul></div>
 <div class="qa"><p class="kick">Common questions</p>
 <b>Is there a contract?</b><p>No. There is no monthly fee, no booking fee and no minimum spend. You can close the account once the balance is zero.</p>
 <b>Can my drivers book for themselves?</b><p>Yes, within the limits you set. You can make bookings over an amount wait for your approval.</p>
 <b>What if there is no partner near one of my vans yet?</b><p>The site tells you before you book. Contact us and we will look for one in that area.</p>
 <b>Who gives the warranty on the work?</b><p>The partner who does the work gives any warranty on it.</p>
</div></div>
 <div class="contact"><div><h2>Business accounts open soon</h2><p>Scan the code or go to <b>motoringcentral.co.uk/business.html</b> to see how it works and try the demo account.</p>
 <p>Call <b>020 4542 3325</b> &nbsp;·&nbsp; WhatsApp <b>07364 144974</b></p><p>Monday to Friday 8am to 6pm, Saturday 9am to 1pm</p><p>Email <b>hello@motoringcentral.co.uk</b></p></div><div class="qr">${K.qr(URL)}</div></div>
 ${K.foot('Prices and terms are correct at 4 December 2026 and may change.',4,T)}</section>`;
return K.doc('The Motoring Central: business accounts',[p1,p2,p3,p4])};
if(require.main===module)(async()=>{const fs=require('fs');const {chromium}=require('playwright');const K=require('./build.js');
 const html=module.exports(K);fs.writeFileSync(__dirname+'/business-accounts.html',html);
 const b=await chromium.launch(process.env.CHROME?{executablePath:process.env.CHROME}:{});const p=await b.newPage();await p.setContent(html,{waitUntil:'load'});await p.waitForTimeout(400);
 const over=await p.evaluate(()=>[...document.querySelectorAll('.page')].map((pg,i)=>{const ft=pg.querySelector('.ft');const last=[...pg.children].filter(c=>c!==ft).pop();return 'p'+(i+1)+':'+Math.round(ft.getBoundingClientRect().top-last.getBoundingClientRect().bottom)+'/'+(pg.scrollHeight-pg.clientHeight)}));
 console.log('(gap/overflow)',over.join(' '));
 await p.pdf({path:__dirname+'/The-Motoring-Central-Business-Accounts.pdf',format:'A4',printBackground:true,preferCSSPageSize:true});
 if(process.env.SHOTS){const n=await p.evaluate(()=>document.querySelectorAll('.page').length);for(let i=0;i<n;i++)await p.locator('.page').nth(i).screenshot({path:process.env.SHOTS+'-p'+(i+1)+'.png'})}
 await b.close()})();
