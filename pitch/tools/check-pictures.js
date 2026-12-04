// Reports, for every picture in the pitch PDFs, how much of it is visible on the page. Anything under 100% is cut off and must be fixed.
// Run from pitch/:  node tools/check-pictures.js
const P=__dirname+'/../';const {chromium}=require('playwright');const K=require(P+'build.js');
(async()=>{const b=await chromium.launch();
for(const n of (process.argv[2]?process.argv[2].split(','):['carwash','mot-station','car-van-dealers','recovery','ev-charging','tyres','business-accounts'])){const m=require(P+n+'.js');const html=m(K);const p=await b.newPage();await p.setContent(html,{waitUntil:'load'});await p.waitForTimeout(500);
 const r=await p.evaluate(()=>[...document.querySelectorAll('.page')].flatMap((pg,i)=>[...pg.querySelectorAll('img')].map(im=>{let c=im.parentElement;const ir=im.getBoundingClientRect();let vis=ir;let q=c;
   // clip by every ancestor with overflow hidden up to the page
   let top=ir.top,bot=ir.bottom,left=ir.left,right=ir.right;while(q&&q!==pg){const s=getComputedStyle(q);if(s.overflow!=='visible'){const r=q.getBoundingClientRect();top=Math.max(top,r.top);bot=Math.min(bot,r.bottom);left=Math.max(left,r.left);right=Math.min(right,r.right)}q=q.parentElement}
   const fh=(bot-top)/ir.height,fw=(right-left)/ir.width;const src=(im.getAttribute('src')||'').slice(0,30);
   return {page:i+1,cls:c.className,nat:im.naturalWidth+'x'+im.naturalHeight,shown:Math.round(ir.width)+'x'+Math.round(ir.height),visH:Math.round(fh*100),visW:Math.round(fw*100),fit:getComputedStyle(im).objectFit+'/'+getComputedStyle(im).objectPosition}})));
 console.log('== '+n);for(const x of r)console.log('  p'+x.page,(x.visH<99||x.visW<99?'CUT ':'ok  '),'visible '+x.visH+'% high, '+x.visW+'% wide','| file',x.nat,'| drawn',x.shown,'|',x.cls,'|',x.fit);await p.close()}
await b.close()})();
