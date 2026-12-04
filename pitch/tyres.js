// proposal for mobile tyre fitters (owner, 1 Dec 2026). Build: node tyres.js
// Facts as the site works today: own prices per rim size and per exact size, extras, call-out in and out of hours,
// mobile / garage / both, booking by the exact tyre size, paid in full when booked, 10% + VAT per completed job,
// paid weekly, the first 10 fitters approved are founding partners.
const build=K=>require('./roadside.js')(K,{aud:'mobile tyre fitters',pick:'Tyre fitter',url:'https://motoringcentral.co.uk/?src=pdf-tyres#tyres',date:'4 December 2026',
 h1a:'More tyre jobs.',h1b:'Your prices, paid up front.',
 lead:'Drivers near you book new tyres, puncture repairs and fitting at your own prices, by their exact tyre size. They pay in full when they book, and the job lands on your dashboard with directions to the car.',
 list:'MOTs, servicing and repairs, tyres, valeting, bodywork, recovery, electric car charging, and cars and vans for sale',
 who2:'When a driver needs tyres, they enter their registration and we fill in their tyre size. They choose budget, mid-range or premium, a day and a time, and see every fitter who covers their postcode with the full fitted price. They book the one they want and pay there and then.',
 vision1:'A driver with a flat or worn tyres should not have to ring round for prices. And good independent fitters deserve to be paid their own price, up front, without paying for leads that go nowhere.',
 why:'We are signing up our founding tyre fitters now, area by area. Every driver in your area who books tyres will be shown the fitters on our network who cover them. We would like yours to be one of the first they see. The first 10 tyre fitters we approve get a <b>&ldquo;Founding partner&rdquo; badge</b> and <b>first place in customers&rsquo; results</b> in their area for three months after the site opens to customers.',
 cards:[['Jobs sent to you','Drivers near you book you online at any time. The job lands on your dashboard and we email you straight away, with directions to the car.'],
  ['Your prices, every size','Budget, mid-range and premium prices for each rim size from 14 to 24 inch, and exact prices for the sizes you stock. Upload your price list as a spreadsheet if you have one.'],
  ['Every extra, your way','Fitting, balancing, new valves and old tyre disposal per tyre, puncture repair, a run-flat extra and locking wheel nut removal. You set each one.'],
  ['Call-outs in and out of hours','One call-out for your working hours and another for evenings and the days you do not normally work. Leave it blank if you do not want out-of-hours jobs.'],
  ['Mobile, garage or both','Go to the driver, have them come to your garage, or both. Garage customers get your address and a map pin.'],
  ['The exact size','Drivers book by their full tyre size, for example 205/55 R16 91V, filled in from their registration. You know what to bring before you set off.'],
  ['Paid before you set off','Every job is paid in full when it is booked. No cash to collect and no unpaid invoices.'],
  ['Your area and your hours','Your base postcode, how far you travel, and the days and hours you work. You are only shown to drivers you can reach, when you are working.'],
  ['Quotes for the rest','A size you have not priced? The driver can ask up to 3 fitters for a fixed price, and you reply from your dashboard.']],
 priceH:'The tyres, the fitting and your call-out',
 priceP:'The driver sees one fitted price, worked out from your own price list: your price for their tyre size and type, plus fitting, balancing, valve and disposal for each tyre, plus your call-out. A job outside your working hours uses your out-of-hours call-out automatically. At your garage there is no call-out.',
 exH:'Example: 2 mid-range 205/55 R16 tyres fitted on the driver&rsquo;s drive on a weekday',ex:[['2 tyres at £70.00','£140.00'],['Fitting, balancing, valve and disposal at £23.00 a tyre','£46.00'],['Call-out in your working hours','£20.00'],['Job price the customer pays you','£206.00']],
 exNote:'Your prices are your own. These figures are only an example. The driver also pays us a separate booking fee on top, which never comes out of your price.',
 steps:[['Join online in about 5 minutes.','Your name, phone and email first, then your business, base postcode, how far you travel, your vans, your hours and your prices. Upload your trade insurance, public liability insurance and a photo ID.'],
  ['We check your documents,','usually within 2 working days, and email you as soon as you are approved.'],
  ['Set your prices once.','Fill in the sizes you sell, or upload your price list. Under each price you see what one tyre costs fitted, so you know exactly what the driver will pay you.'],
  ['A driver books you.','They enter their registration, their tyre size is filled in, and they choose the tyres, the day and the time. They see your fitted price and your reviews.'],
  ['They pay in full.','The job appears on your dashboard with the exact tyre size, the address and the customer\'s phone number, and you get an email.'],
  ['Tap "On my way".','The customer gets an email straight away. Navigate opens directions to the spot they pinned on the map.'],
  ['Fit the tyres and tap "Job done".','The customer is asked to leave you a review.'],
  ['You are paid.','Every week, to your bank: automatically through Stripe or by bank transfer, your choice. Your statement lists every job and every payment.']],
 dash:['Every booked job with the tyre size, the address and the phone number','Navigate, Call and Message buttons on each job','Your full price list: rim sizes, exact sizes, extras and call-outs','Upload your price list as a spreadsheet, or download a template','Base postcode, travel distance, working days and hours','Weekly payout statements'],
 cust:['Messages: you and the customer can message each other about the job, and each of you is emailed','The customer is emailed when you are on the way and when the job is done','Your own profile page with reviews from customers','Quote requests for sizes you have not priced'],
 tipH:'Do you also have a garage or unit?',tipP:'Choose "Both" when you join. Drivers can then book you at your garage in your opening hours, with your address and a map pin, as well as at their home or work.',
 seeH:'What the driver sees',seeP:'Your prices, worked out for the driver\'s exact tyre size, with every line shown. No hidden extras and no surprises on the day.',seeImg:'tyres-c',seeCap:'The tyre booking on our preview site, with a sample fitter and sample prices.',
 seeA:['The tyre size from the driver\'s registration, which they can check and change','Budget, mid-range or premium, how many, and run-flat if they need it','Each fitter who covers them, with the full price including our booking fee','Every line of the price: tyres, fitting, balancing, valves, disposal and call-out'],
 seeB:['Choose to have you come to them, or to go to your garage','Pick a day and a time','Pin the exact spot on a map, so you can find the car','Book and pay there and then'],
 see2:'<div style="display:grid;grid-template-columns:36mm 1fr;gap:6mm;align-items:center;margin-top:3mm">'+K.shot('tyres-fit-c')+'<div class="card yel"><h3>Your side: see your fitted price as you type</h3><p>When you set your prices, the amount under each box is what one tyre costs the driver fitted: your tyre price plus your fitting, balancing, valve and disposal. Change your fitting price and every box updates. Prices that look like a typing slip are flagged before you save.</p></div></div>',
 loop:'Every driver who books an MOT, a service or a valet with us will need tyres sooner or later, and businesses with vans can ask you for quotes from their business account. The more of the trade that joins, the more work there is for each member.',
 before:'start work on a car',inspSet:'insp-t',inspSample:'tyre job',
 job:200,jobName:'A £200.00 tyre job',
 need:['Your business name, base postcode and phone number','Whether you are mobile, at a garage or both, and your garage address','Your prices: call-out, fitting and extras, and the tyres you sell','Your trade insurance certificate','Your public liability insurance certificate','A photo ID: passport, UK driving licence or national ID card'],
 qa:[['Who sets the price?','You do, for every size, type and extra. Customers see your fitted price before they choose you.'],['Who supplies the tyres?','You do, from your van stock or your wholesaler, at the prices you set.'],['When am I paid?','Every week, to your bank: automatically through Stripe or by bank transfer, your choice. Every job is paid for when it is booked.'],['Am I tied in?','No. There is no contract and no monthly fee. Leave whenever you like.']]});
module.exports=build;
if(require.main===module)(async()=>{const fs=require('fs');const {chromium}=require('playwright');const K=require('./build.js');
 const html=build(K);fs.writeFileSync(__dirname+'/tyres.html',html);
 const b=await chromium.launch(process.env.CHROME?{executablePath:process.env.CHROME}:{});const p=await b.newPage();await p.setContent(html,{waitUntil:'load'});await p.waitForTimeout(400);
 const over=await p.evaluate(()=>[...document.querySelectorAll('.page')].map((pg,i)=>{const ft=pg.querySelector('.ft');const last=[...pg.children].filter(c=>c!==ft).pop();return 'p'+(i+1)+':'+Math.round(ft.getBoundingClientRect().top-last.getBoundingClientRect().bottom)+'/'+(pg.scrollHeight-pg.clientHeight)}));
 console.log('(gap/overflow)',over.join(' '));
 await p.pdf({path:__dirname+'/The-Motoring-Central-Mobile-Tyre-Fitters.pdf',format:'A4',printBackground:true,preferCSSPageSize:true});
 if(process.env.SHOTS){const n=await p.evaluate(()=>document.querySelectorAll('.page').length);for(let i=0;i<n;i++)await p.locator('.page').nth(i).screenshot({path:process.env.SHOTS+'-p'+(i+1)+'.png'})}
 await b.close()})();
