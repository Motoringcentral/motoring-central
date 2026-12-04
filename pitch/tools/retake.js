// Retakes the screen pictures used in the pitch PDFs from a local copy of the site, using the built-in sample accounts.
// Rule: a picture never ends through a line of text, a field, a button or a box. The cut is always in clear space.
// Run from the repo root:   python3 -m http.server 8765 --bind 127.0.0.1 &     node pitch/tools/retake.js [phones|wide|join|all]
const {chromium}=require('playwright');const C=require('./insp-common.js');const OUT=__dirname+'/../img/';
const BASE=process.env.MC_BASE||'http://127.0.0.1:8765/';const what=process.argv[2]||'all';const NOW=new Date('2026-12-04T09:05:00');
const HIDE='#hub-btn,.ckbar,.banner,#mctoast,.launch,[class*=totop],#totop,.actions,#toast{display:none!important}';
// every rectangle a cut must not pass through: text, fields, buttons, drawings, and any box with its own border or background
const BLOCKS=()=>{const out=[];const tr=c=>!c||c==='transparent'||/rgba\(.*,\s*0\)$/.test(c);
 for(const e of document.querySelectorAll('body *')){if(!e.offsetWidth||!e.offsetHeight)continue;const cs=getComputedStyle(e);if(cs.visibility==='hidden'||cs.position==='fixed')continue;
  if(e.closest('svg')&&e.tagName.toLowerCase()!=='svg')continue;const tag=e.tagName.toLowerCase();
  const leaf=/^(input|select|textarea|button|svg|canvas|img|video)$/.test(tag)||[...e.childNodes].some(n=>n.nodeType===3&&n.textContent.trim());
  const holder=e.matches('.card,section,main,form,header')||e.querySelector('.card,section.card');
  const box=!holder&&((parseFloat(cs.borderTopWidth)>0&&cs.borderTopStyle!=='none'&&!tr(cs.borderTopColor))||(parseFloat(cs.borderBottomWidth)>0&&cs.borderBottomStyle!=='none'&&!tr(cs.borderBottomColor))||!tr(cs.backgroundColor));
  if(!leaf&&!box)continue;const r=e.getBoundingClientRect();out.push([r.top+scrollY,r.bottom+scrollY,r.left+scrollX,r.right+scrollX,leaf?1:0])}return out};
// text, fields and buttons need m px of clear space; a plain box (a row with a rule under it) may be cut exactly on its edge, never through it
const clean=(bl,y,x0,x1,m)=>!bl.some(b=>b[3]>x0+1&&b[2]<x1-1&&(b[4]?(b[0]-m<y&&y<b[1]+m):(b[0]+1<y&&y<b[1]-1)));
// shots: [{x,w,y0:[lo,pref,hi]}]. Find one height in [hLo,hHi], as near to hWant as possible, where every shot ends in clear space.
function solve(bl,shots,hLo,hHi,hWant,m){let best=null;for(let H=hLo;H<=hHi;H++){const st=[];let cost=Math.abs(H-hWant);
  for(const s of shots){let pick=null;for(let y=s.y0[0];y<=s.y0[2];y++){if(clean(bl,y+H,s.x,s.x+s.w,m)&&(pick===null||Math.abs(y-s.y0[1])<Math.abs(pick-s.y0[1])))pick=y}if(pick===null){st.length=0;cost=1e9;break}st.push(pick);cost+=Math.abs(pick-s.y0[1])*0.2}
  if(cost<1e9&&(!best||cost<best.cost))best={H,st,cost}}return best}
(async()=>{const b=await chromium.launch({args:['--lang=en-GB'],env:Object.assign({},process.env,{LANG:'en_GB.UTF-8',LC_ALL:'en_GB.UTF-8',LANGUAGE:'en_GB'})});
 async function ctxFor(w,dsf,touch){const ctx=await b.newContext({viewport:{width:w,height:900},deviceScaleFactor:dsf,hasTouch:!!touch,locale:'en-GB',timezoneId:'Europe/London'});
  await ctx.route('**/*',r=>{const u=r.request().url();return (u.startsWith(BASE)||/fonts\.(googleapis|gstatic)\.com/.test(u))?r.continue():r.abort()});
  await ctx.addInitScript(()=>{try{localStorage.setItem('mc-cookie','{"a":1}')}catch(e){}});return ctx}
 async function login(ctx,em){const p=await ctx.newPage();await p.clock.setFixedTime(NOW);await p.goto(BASE+'index.html#login');await p.waitForTimeout(2000);
  await p.fill('#lg-mail',em);await p.fill('#lg-pass','demo1234');await p.click('#lg-form button[type=submit]');await p.waitForTimeout(2500);await p.evaluate(()=>{location.hash='dashboard'});await p.waitForTimeout(2000);return p}
 const save=(t,file,x,y,w,h)=>t.screenshot({path:OUT+file,type:'jpeg',quality:92,fullPage:true,clip:{x,y,width:w,height:h}});
 // ---- the three phone screens of an inspection form ----
 async function phones(em,btn,prefix,fill,secs,nth){const ctx=await ctxFor(430,3,true);const p=await login(ctx,em);
  const all=p.locator('#dash-body button:visible, #dash-body a:visible',{hasText:btn});if(!(await all.count())){console.log('NO BUTTON',btn,'for',em);await ctx.close();return}
  const loc=all.nth(Math.min(nth||0,(await all.count())-1));
  const [np]=await Promise.all([ctx.waitForEvent('page',{timeout:8000}).catch(()=>null),loc.click()]);const t=np||p;await t.waitForTimeout(3000);await t.clock.setFixedTime(NOW).catch(()=>{});
  const S=i=>t.locator('section.card').nth(i);await fill(t,S);
  await t.addStyleTag({content:HIDE+'body{padding-bottom:500px!important}'});
  // a phone is not one exact width: try widths near 430 until all three screens can end in clear space at one shared height
  let r=null,W=430;for(const w of [430,428,432,426,434,424,436,422,438,420,440,418,416,414,412,410,408,406,404,402,400]){await t.setViewportSize({width:w,height:900});await t.evaluate(()=>scrollTo(0,0));await t.waitForTimeout(350);
   const bl=await t.evaluate(BLOCKS);const box=await t.evaluate(()=>[...document.querySelectorAll('section.card')].map(e=>{const q=e.getBoundingClientRect();return [Math.round(q.top+scrollY),Math.round(q.bottom+scrollY)]}));
   const shots=[{x:0,w,y0:[0,0,0]},...secs.map(i=>({x:0,w,y0:[box[i-1][1]+2,box[i][0]-8,box[i][0]-3]}))];
   if(process.env.DBG){const rng=a=>{const o=[];let st=null,pv=null;for(const v of a){if(st===null){st=pv=v}else if(v===pv+1){pv=v}else{o.push(st+'-'+pv);st=pv=v}}if(st!==null)o.push(st+'-'+pv);return o.join(' ')};
     console.log(prefix,'w',w,shots.map(sh=>{const ok=[];for(let H=Math.round(w*1.66);H<=Math.round(w*1.84);H++){let any=false;for(let y=sh.y0[0];y<=sh.y0[2];y++)if(clean(bl,y+H,sh.x,sh.x+sh.w,4))any=true;if(any)ok.push(H)}return '['+rng(ok)+']'}).join('  '))}
   r=solve(bl,shots,Math.round(w*1.66),Math.round(w*1.84),Math.round(w*1.75),4);if(r){W=w;break}}
  if(!r){console.log('NO CLEAN CUT for',prefix,'booking',nth||0);await ctx.close();return false}
  const names=['-1-c.jpg','-2-c.jpg','-4-c.jpg'];for(let i=0;i<3;i++)await save(t,prefix+names[i],0,r.st[i],W,r.H);
  console.log(prefix,'phones: width',W,'height',r.H,'starts',r.st.join(','),'| booking:',(await S(0).innerText()).replace(/\s*\n+\s*/g,' / ').slice(0,110));await ctx.close();return true}
 const fillInsp=async(t,S)=>{await t.fill('#tech','Chris Ward');await t.fill('#mileage','48210');
  await C.pin(t,S(3),0.30,0.20,'Scratch',2);await C.pin(t,S(3),0.72,0.52,'Dent',1);await C.pin(t,S(3),0.36,0.86,'Scuff',2)};
 const fillPdi=async(t,S)=>{await t.fill('#staff','Sam Hughes');await t.fill('#mileage','61200');await t.fill('#bname','Jordan Ellis');await t.fill('#bphone','07700 900456');
  await S(1).locator('button',{hasText:/^Buyer collecting$/}).click().catch(()=>{});await S(1).locator('button',{hasText:/^3 months$/}).click().catch(()=>{});
  await S(4).locator('button',{hasText:'Mark everything not yet answered as OK'}).click();await t.waitForTimeout(400);
  for(const [k,v] of [['Spare key','Advise'],['Service history handed over','Fixed']]){const r=S(4).locator('div,li,tr').filter({hasText:new RegExp('^\\s*'+k)}).filter({has:t.locator('button')}).last();await r.locator('button',{hasText:new RegExp('^'+v+'$')}).first().click().catch(()=>console.log('fail',k))}};
 if(what==='garage'){for(let n=0;n<4;n++){if(await phones('garage@demo.com','Start vehicle inspection','insp-g',fillInsp,[3,7],n))break}}
 if(what==='phones'||what==='all'){
  await phones('recovery@demo.com','Start vehicle inspection','insp',fillInsp,[3,7]);
  for(let n=0;n<4;n++){if(await phones('garage@demo.com','Start vehicle inspection','insp-g',fillInsp,[3,7],n))break} // the first sample booking whose screens all end in clear space
  await phones('tyres@demo.com','Start vehicle inspection','insp-t',fillInsp,[3,7]);
  await phones('dealer@demo.com',/^PDI$/,'pdi',fillPdi,[4,9])}
 // ---- the two wide screens on "The whole picture" page: trade market and jobs board. Each ends in clear space, as near to the same height as it can ----
 if(what==='wide'||what==='all'){const w=1180,ctx=await ctxFor(w,2),p=await login(ctx,'dealer@demo.com');let want=Math.round(w*0.77);
  for(const [hash,sel,file] of [['trade','#v-trade','trade-c.jpg'],['jobs','#v-jobs','jobs-c.jpg']]){await p.evaluate(h=>{location.hash=h},hash);await p.waitForTimeout(2200);
   await p.addStyleTag({content:HIDE+'header{display:none!important}body{padding-bottom:500px!important}'});await p.evaluate(()=>scrollTo(0,0));await p.waitForTimeout(500);const bl=await p.evaluate(BLOCKS);
   const r=await p.evaluate(s=>{const e=document.querySelector(s).getBoundingClientRect();return [Math.round(e.left+scrollX),Math.round(e.top+scrollY),Math.round(e.width),Math.round(e.height)]},sel);
   let H=null;for(let d=0;d<200&&H===null;d++)for(const h of [want+d,want-d])if(H===null&&[-2,-1,0,1,2].every(k=>clean(bl,r[1]+h+k,r[0],r[0]+r[2],3)))H=h;
   if(H===null){console.log('NO CLEAN CUT for',file);continue}await save(p,file,r[0],r[1],r[2],H);console.log(file,r[2]+'x'+H);want=H}
  await ctx.close()}
 // ---- the car wash join page as drivers of the live site see it (sign-up mode), on a phone: the whole top block ----
 if(what==='join'||what==='all'){const ctx=await ctxFor(400,2,true);const p=await ctx.newPage();await p.goto(BASE+'index.html?live=1#car-washes');await p.waitForTimeout(3000);
  await p.addStyleTag({content:HIDE+'#ckbar{display:none!important}'});await p.evaluate(()=>scrollTo(0,0));await p.waitForTimeout(400);
  const r=await p.evaluate(()=>{const e=document.querySelector('#v-carwash .hero').getBoundingClientRect();return [Math.round(e.top+scrollY),Math.round(e.height)]});
  await save(p,'cw-join.jpg',0,r[0],400,r[1]);console.log('cw-join.jpg 400x'+r[1],'| sign-up mode:',await p.evaluate(()=>window.MC_SIGNUP));await ctx.close()}
 // ---- the recovery company's booked jobs: whole jobs only ----
 if(what==='dash'||what==='all'){const w=1180,ctx=await ctxFor(w,2),p=await login(ctx,'recovery@demo.com');await p.addStyleTag({content:HIDE+'body{padding-bottom:500px!important}'});await p.evaluate(()=>scrollTo(0,0));await p.waitForTimeout(500);
  const card=p.locator('#dash-body .card:visible',{has:p.locator('h2,h3',{hasText:/booked jobs/i})}).first();if(!(await card.count())){console.log('NO jobs card:',await p.evaluate(()=>[...document.querySelectorAll('#dash-body .card h2,#dash-body .card h3')].filter(e=>e.offsetWidth).map(e=>e.textContent.trim().slice(0,30)).join(' | ')))}
  else{const bl=await p.evaluate(BLOCKS);const r=await card.evaluate(e=>{const q=e.getBoundingClientRect();return [Math.round(q.left+scrollX),Math.round(q.top+scrollY),Math.round(q.width),Math.round(q.height)]});
   let H=r[3];if(H>r[2]*0.95){H=null;const want=Math.round(r[2]*0.72);for(let d=0;d<260&&H===null;d++)for(const h of [want+d,want-d])if(H===null&&[-2,-1,0,1,2].every(k=>clean(bl,r[1]+h+k,r[0],r[0]+r[2],3)))H=h}
   if(H===null)console.log('NO CLEAN CUT for recovery-c.jpg');else{await save(p,'recovery-c.jpg',r[0],r[1],r[2],H);console.log('recovery-c.jpg',r[2]+'x'+H,'of card',r[3])}}
  await ctx.close()}
 await b.close()})();
