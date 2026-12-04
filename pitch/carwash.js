// proposal for hand car washes (owner, 3 Dec 2026). Build: node carwash.js
// Facts: car washes join and set their own prices by wash type and vehicle size (live now). Drivers pay in the app,
// no booking fee for drivers, 10% + VAT per wash, paid weekly. Wash passes, the kiosk screen and proof videos are built
// (4 Dec 2026); drivers start buying passes when the site opens to the public. The first 10 car washes approved are founding partners.
// Never a launch date: "signing up now" and "from the day we open to the public".
const I=require('./carwash-icons.js');
const build=K=>{const T=6,F='A proposal for hand car washes · The Motoring Central',tag='Hand car washes';
const URL='https://motoringcentral.co.uk/?src=pdf-carwash#car-washes',DEMO='https://motoringcentral.co.uk/#mydemo-d23cae0a618a';
const css=`<style>
.vh{display:flex;flex-direction:column;align-items:center;gap:1mm;font-size:8.6pt}.vh svg{width:15mm;height:7.5mm}
.pl th{text-align:center;vertical-align:bottom;padding:2mm 1.6mm}.pl th:first-child{text-align:left}
.pl td{vertical-align:middle;text-align:center;font-weight:700;font-size:11pt}.pl td:first-child{text-align:left;font-weight:400;font-size:9.6pt}
.pl .wn{display:grid;grid-template-columns:17mm 1fr;gap:3mm;align-items:center}.pl .wn svg{width:17mm;height:13mm}.pl .wn b{display:block;font-size:10.6pt}
.pl th .vh{color:#fff}.pl th .vh svg{background:#fff;border-radius:1.6mm;padding:.8mm 1mm;width:16mm;height:8.5mm}
.prev{display:inline-block;background:#FFD43B;color:#0B1C35;font-size:7.6pt;font-weight:800;letter-spacing:.08em;text-transform:uppercase;border-radius:99px;padding:.6mm 2.6mm;margin-bottom:1.6mm}
.ph{border:.8pt solid #9FB0C6;border-radius:3mm;overflow:hidden;background:#0B1C35}.ph img{display:block;width:100%}
</style>`;
const step=(b,t)=>`<div class="step"><p><b>${b}</b> ${t}</p></div>`;
const card=(h,p,c)=>`<div class="card${c?' '+c:''}"><h3>${h}</h3><p>${p}</p></div>`;
const shotP=(n,cap,w)=>K.shot(n,cap,w).replace('class="shot"','class="shot ph"');

const p1=`<section class="page c2">${css}<div class="cover">
 <div class="brand"><div class="lg">${K.LOGO}</div><div><b>The Motoring Central</b><small>Buy. Fix. Clean. Rescue.</small></div></div>
 <p class="kick">A proposal for hand car washes</p>
 <h1>More cars through your bays.<br><em>Paid before they arrive.</em></h1>
 <p class="lead">Drivers and business fleets near you choose your car wash, pick a wash and pay in the app at your own prices. They drive in, show a code, and you wash the car. The money comes to you every week.</p></div>
 <div class="stats"><div class="stat"><b>Your prices</b><span>for every wash and every size of vehicle. Drivers pay exactly that, with no booking fee added</span></div><div class="stat"><b>Paid up front</b><span>every wash is paid before the car arrives. No card machine and no cash to count for it</span></div><div class="stat"><b>Paid weekly</b><span>to your bank, automatically through Stripe or by bank transfer: your choice</span></div></div>
 <div style="display:grid;grid-template-columns:1fr 54mm;gap:7mm;align-items:start">
 <div><p class="kick">Who we are</p><h2>One place for everything a car needs</h2>
 <p>The Motoring Central is a new UK website where drivers and businesses find and book checked local motor trades in one place: MOT stations, mechanics, tyre fitters, valeters, bodywork, recovery, electric car charging, and now hand car washes.</p>
 <p>Every partner is checked before they join. Drivers see the price before they pay, and they pay in the app.</p>
 <p class="kick" style="margin-top:4mm">How it works for a driver</p>
 <div class="steps">${step('They open the app or the website','and see the hand car washes near them, with your prices, your opening hours, your reviews and your logo.')}
 ${step('They choose a wash and the size of their car,','for example Inside and out on a medium car.')}
 ${step('They pay there and then,','your price and nothing more. They get a wash pass with a 4-digit code, a QR code and their number plate.')}
 ${step('They drive in','today or tomorrow, show the pass, and you wash the car.')}</div></div>
 <div>${shotP('cw-join','Your join page, live now at motoringcentral.co.uk/#car-washes')}</div></div>
 ${K.foot(F,1,T)}</section>`;

const p2=`<section class="page t1">${K.head(tag)}
 <p class="kick">How it works for you</p><h2>One screen at your kiosk</h2>
 <p>Open <b>Today&rsquo;s wash passes</b> on a phone or tablet at your kiosk. Every car that has paid shows up there with its number plate, the wash and the price. When a car drives in, type the code or the plate, or scan the QR code. Wash the car and tap <b>Done</b>. That is all your staff need to do.</p>
 <span class="prev">Try this screen in the demo: see page 5</span>
 ${shotP('cw-kiosk-video','Your kiosk screen, with your own logo at the top. Sample car wash, sample cars and prices. A fleet car shows the company it belongs to.')}
 <div class="three" style="margin-top:1mm">
 ${card('Only paid cars','A pass only appears once the driver has paid. It works once, at your car wash only, and runs out at the end of the next day.')}
 ${card('Nothing to chase','You are paid for every pass marked Done. A pass that is never used is refunded to the driver automatically, so nobody argues at the kiosk.')}
 ${card('Busy? Still easy','Passes come in through the day and do not book a time slot. Cars queue like any other customer, so your bays run as they always do.')}</div>
 <div class="card sky" style="margin-top:3mm"><h3>Proof videos: protection against unfair claims and reviews</h3><p>Tap <b>Video before</b> to film the car as it arrives, showing any marks it already has, and <b>Video after</b> to show the finished wash. Up to 20 seconds, no sound. Each clip is kept with the pass, its number plate and the time, for 90 days (a year if there is a claim). Only you and our team can watch it, so a wrong claim or an unfair review can be checked. Optional.</p></div>
 ${K.foot(F,2,T)}</section>`;

const W=[['outside','Outside wash','Hand wash, rinse and dry',[8,10,12,15]],['inside','Inside and out','Outside wash, hoover and wipe down inside',[15,18,20,25]],['valet','Mini valet','Inside and out, plus tyres, glass and a shine',[25,30,35,40]]];
const SZ=[['small','Small car'],['medium','Medium car'],['large','Large car or 4x4'],['van','Van']];
const p3=`<section class="page t1">${K.head(tag)}
 <p class="kick">Your price list</p><h2>You set every price. Drivers see it with pictures.</h2>
 <p>Set a price for each wash and each size of vehicle. Use our three washes or add your own, up to ten, such as Wash and wax or Engine bay clean. Leave a box empty if you do not do that size. Drivers pay exactly the price you set.</p>
 <table class="pl"><tr><th style="width:38%">Wash</th>${SZ.map(([k,n])=>`<th><div class="vh">${I.veh(k)}${n}</div></th>`).join('')}</tr>
 ${W.map(([k,n,d,p])=>`<tr><td><div class="wn">${I.wash(k)}<div><b>${n}</b>${d}</div></div></td>${p.map(v=>`<td>&pound;${v}</td>`).join('')}</tr>`).join('')}</table>
 <p class="note" style="margin-top:-1mm">These are example prices. Yours are your own, and you can change them at any time from your dashboard.</p>
 <div style="display:grid;grid-template-columns:1fr 1fr;gap:5mm;align-items:start;margin-top:2mm">
 <div>${shotP('cw-prices','Your prices in your dashboard, live now. Each size of vehicle has a picture.')}</div>
 <div><h3>What each wash earns you</h3><table><tr><th>Driver pays</th><th class="n">Our fee: 10% + VAT</th><th class="n">You keep</th></tr>
 <tr><td>&pound;10.00</td><td class="n">&minus;&pound;1.20</td><td class="n"><b>&pound;8.80</b></td></tr>
 <tr><td>&pound;18.00</td><td class="n">&minus;&pound;2.16</td><td class="n"><b>&pound;15.84</b></td></tr>
 <tr><td>&pound;30.00</td><td class="n">&minus;&pound;3.60</td><td class="n"><b>&pound;26.40</b></td></tr>
 <tr class="hl"><td>A Saturday: 20 cars at &pound;15</td><td class="n">&minus;&pound;36.00</td><td class="n">&pound;264.00</td></tr></table>
 <p style="font-size:9.4pt;margin-top:2mm"><b>Card fees and payouts: we pay them.</b> The card fee on every payment and the cost of your weekly payout come out of our fee, not yours. You keep exactly what the table shows.</p>
 <p class="note">Our fee is only taken on washes you mark Done. No monthly or sign-up fee. VAT registered? Claim back the VAT on our fee.</p></div></div>
 <div class="card yel" style="margin-top:1mm"><h3>Your regulars stay yours</h3><p>Customers who walk in and pay you at the kiosk carry on exactly as now. We charge nothing on them. Our fee is only on cars that come to you through us.</p></div>
 ${K.foot(F,3,T)}</section>`;

const p4=`<section class="page t1">${K.head(tag)}
 <p class="kick">Your logo</p><h2>Your brand, on every pass</h2>
 <div style="display:grid;grid-template-columns:1fr 50mm;gap:7mm;align-items:start">
 <div><p>Add your logo when you sign up, or later from your dashboard under <b>Set-up, Logo and website</b>. It shows on:</p>
 <ul class="tick"><li>Your car wash in the list drivers choose from</li><li>Your profile page with your reviews</li><li>Every wash pass a driver shows at your kiosk</li><li>The top of your kiosk screen</li></ul>
 <p>Any PNG or JPG works. We size it for you.</p>
 ${shotP('cw-logo','Adding your logo in your dashboard, live now. Shown with a sample logo.')}</div>
 <div><span class="prev">Example</span>${shotP('cw-pass','The wash pass on the driver&rsquo;s phone, with your logo.')}</div></div>
 <p class="kick" style="margin-top:2mm">Business fleets</p><h2>Vans and company cars, paid by the company</h2>
 <div class="three">
 ${card('One account, many vans','Plumbers, couriers and other firms with vans use our business accounts. Their drivers can pick your car wash, and the company pays.')}
 ${card('Limits they set','The firm sets which vans can be washed and how much each driver can spend, so their drivers can use you without checking first.','sky')}
 ${card('A statement for them','Each fleet wash shows on the company&rsquo;s monthly statement with the plate and the date. Your side is the same: a pass, a wash, Done.')}</div>
 <div class="two" style="margin-top:5mm"><div class="card navy"><h3>Founding partner: 10 places</h3><p>The first 10 hand car washes we approve get a <b style="color:#FFD43B">Founding partner badge</b> and first place in drivers&rsquo; results in their area for three months after we open to the public.</p></div><div class="card sky"><h3>Fair work</h3><p>When you join you confirm that everyone who works at your car wash has the right to work in the UK and is paid at least the minimum wage. Members of the Responsible Car Wash Scheme get a badge on their listing, which fleets look for.</p></div></div>
 ${K.foot(F,4,T)}</section>`;

const pD=`<section class="page t1">${K.head(tag)}
 <p class="kick">Try it yourself</p><h2>Open the demo on your phone</h2>
 <p>The demo opens the real car wash dashboard with a sample car wash and six cars that have paid today. A short guide takes you round in about two minutes. Press anything: nothing is saved, charged or sent.</p>
 <div style="display:grid;grid-template-columns:64mm 1fr;gap:6mm;align-items:start">
 <div>${shotP('cw-demo-phone','The demo on a phone: code 4827 found, ready for Done.')}</div>
 <div><div class="steps">${step('See the cars that have paid today','on your kiosk screen, with number plates, washes and prices.')}
 ${step('A car drives in.','Type the driver&rsquo;s code 4827, tap Find, wash the car and tap Done.')}
 ${step('See what you are paid:','every wash, our fee and what you keep, week by week.')}
 ${step('Change a price','on your price list, or add a wash of your own.')}
 ${step('Add your logo.','It appears at the top of your kiosk screen straight away.')}</div>
 <div class="contact" style="grid-template-columns:1fr 27mm;margin-top:4mm"><div><h2 style="font-size:13pt">Scan to open the demo</h2><p style="font-size:9pt">Or go to<br><b>motoringcentral.co.uk/#mydemo-d23cae0a618a</b></p></div><div class="qr" style="width:27mm;height:27mm">${K.qr(DEMO)}</div></div></div></div>
 <div style="display:grid;grid-template-columns:1.55fr 1fr;gap:5mm;align-items:start;margin-top:3mm">
 <div>${shotP('cw-demo-kiosk','Finding a pass on a computer or tablet, with the car wash&rsquo;s logo at the top.')}</div>
 <div>${shotP('cw-demo-money','Money: every wash marked Done, our fee and what you keep.')}</div></div>
 ${K.foot(F,5,T)}</section>`;
const row=(a,b)=>`<tr><td><b>${a}</b></td><td>${b}</td></tr>`;
const p5=`<section class="page t3">${K.head(tag)}
 <div class="two"><div><p class="kick">What you get</p>
 <table><tr><th style="width:38%">You get</th><th>What it means</th></tr>
 ${row('New customers','Drivers and fleets near you who did not know you were there')}
 ${row('Paid up front','Every pass is paid before the car arrives')}
 ${row('Your prices','You set them. Drivers pay no booking fee on top')}
 ${row('A simple screen','Find the car, wash, tap Done. Add a proof video if you like')}
 ${row('Weekly payouts','To your bank, with a statement. Stripe or bank transfer: you choose')}
 ${row('Your logo and reviews','Drivers see who you are and what others thought')}
 ${row('No tie-in','No contract, no monthly fee. Leave when you like')}</table></div>
 <div><p class="kick">Joining takes about 5 minutes</p>
 <div class="steps">${step('Apply online','at motoringcentral.co.uk/#car-washes: your car wash, address, opening hours, how many cars at once, and your prices.')}
 ${step('Add your logo,','if you have one. You can do it later.')}
 ${step('Upload your documents:','trade insurance, public liability insurance and a photo ID.')}
 ${step('We check them,','usually within 2 working days, and email you when you are approved.')}
 ${step('Choose how you are paid','automatically through Stripe or by bank transfer. Then cars start to arrive.')}</div>
 <p class="kick" style="margin-top:5mm">What you need</p><ul class="tick"><li>Your car wash name, address and opening hours</li><li>Your prices for each wash and vehicle size</li><li>Your trade insurance and public liability insurance</li><li>A photo ID: passport, UK driving licence or national ID card</li><li>Your logo, if you have one</li></ul></div></div>
 <div class="two" style="margin-top:3mm"><div class="qa"><p class="kick">Common questions</p>
 <b>Do I need new equipment?</b><p>No. A phone or tablet at the kiosk is enough.</p>
 <b>What if a driver says the wash was poor?</b><p>They can tell us after the wash. We look at it with you before anything is decided.</p>
 <b>Can I change my prices?</b><p>Yes, at any time from your dashboard.</p></div>
 <div class="card yel"><h3>In fairness</h3><p>We are signing up car washes now, area by area. Drivers and fleets start booking and paying from the day we open to the public. Your kiosk screen and the driver&rsquo;s wash pass are built, and you can try the kiosk in the demo now. We cannot promise you a number of cars. What we can promise: your prices, no cost until a car is washed, and your money every week.</p></div></div>
 <div class="contact"><div><h2>Join as a founding car wash</h2><p>Scan the code or go to <b>motoringcentral.co.uk/#car-washes</b></p><p>Questions? Email <b>partners@motoringcentral.co.uk</b></p></div><div class="qr">${K.qr(URL)}</div></div>
 <div class="sign"><div>Car wash name</div><div>Date</div></div>
 ${K.foot(F,6,T)}</section>`;
return K.doc('Hand car washes · The Motoring Central',[p1,p2,p3,p4,pD,p5])};
module.exports=build;
if(require.main===module)(async()=>{const fs=require('fs');const {chromium}=require('playwright');const K=require('./build.js');
 const html=build(K);fs.writeFileSync(__dirname+'/carwash.html',html);
 const b=await chromium.launch(process.env.CHROME?{executablePath:process.env.CHROME}:{});const p=await b.newPage();await p.setContent(html,{waitUntil:'load'});await p.waitForTimeout(400);
 const over=await p.evaluate(()=>[...document.querySelectorAll('.page')].map((pg,i)=>{const ft=pg.querySelector('.ft');const last=[...pg.children].filter(c=>c!==ft&&c.tagName!=='STYLE').pop();return 'p'+(i+1)+':'+Math.round(ft.getBoundingClientRect().top-last.getBoundingClientRect().bottom)+'/'+(pg.scrollHeight-pg.clientHeight)}));
 console.log('(gap/overflow)',over.join(' '));
 await p.pdf({path:__dirname+'/The-Motoring-Central-Hand-Car-Washes.pdf',format:'A4',printBackground:true,preferCSSPageSize:true});
 if(process.env.SHOTS){const n=await p.evaluate(()=>document.querySelectorAll('.page').length);for(let i=0;i<n;i++)await p.locator('.page').nth(i).screenshot({path:process.env.SHOTS+'-p'+(i+1)+'.png'})}
 await b.close()})();
