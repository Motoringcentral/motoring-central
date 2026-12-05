// node og.js : draws the sharing picture (og-network.jpg, 1200 x 630) next to this file, from map.jpg. Copy the result to img/og-network.jpg.
const fs=require('fs');const {chromium}=require('playwright');
const map='data:image/jpeg;base64,'+fs.readFileSync(__dirname+'/map.jpg').toString('base64');
const S=['MOTs','Cars &amp; vans for sale','Valeting','Hand car wash','Body shops','Alloy wheels','Recovery','Mobile EV charging','Tyres','Locksmiths','Auto electrics','Driving lessons'];
const html=`<!doctype html><html><head><meta charset="utf-8"><style>
*{box-sizing:border-box;margin:0}body{width:1200px;height:630px;overflow:hidden;font-family:Inter,Arial,sans-serif;color:#fff;background:#061226}
.bg{position:absolute;left:0;top:0;width:1200px;height:630px;object-fit:cover;object-position:50% 0}
.k{position:absolute;left:58px;top:50px;font-size:20px;font-weight:700;letter-spacing:.2em;color:#38BDF8}
h1{position:absolute;left:56px;top:84px;font-size:64px;line-height:74px;font-weight:800;letter-spacing:-.015em}h1 span{color:#FFD15C}
.p{position:absolute;left:58px;top:252px;font-size:24px;line-height:34px;color:#D5DEEA}
.g{position:absolute;left:58px;top:334px;width:624px;display:grid;grid-template-columns:repeat(3,1fr);gap:8px 10px}
.g div{height:44px;border:1.5px solid #2A5A9A;border-radius:8px;background:rgba(18,40,78,.72);font-size:16px;font-weight:600;display:flex;align-items:center;padding-left:13px;white-space:nowrap}
.g div:before{content:"";width:8px;height:8px;border-radius:50%;background:#38BDF8;margin-right:11px;flex:none}
.u{position:absolute;left:58px;top:562px;display:flex;align-items:center;gap:14px;font-size:26px;font-weight:800}.u i{color:#38BDF8;font-style:normal}
.lg{width:40px;height:40px}</style></head><body><img class="bg" src="${map}">
<div class="k">THE UK'S GROWING NETWORK</div><h1>One network.<br><span>Every motoring trade.</span></h1>
<div class="p">Everything your car needs,<br>from checked local businesses.</div>
<div class="g">${S.map(x=>'<div>'+x+'</div>').join('')}</div>
<div class="u"><div class="lg"><svg viewBox="0 0 120 120" width="100%" height="100%"><path d="M30.3 89.7 A42 42 0 1 1 89.7 89.7" fill="none" stroke="#38BDF8" stroke-width="9" stroke-linecap="round"/><polyline points="38,82 38,46 60,68 82,46 82,82" fill="none" stroke="#fff" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"/><circle cx="60" cy="68" r="8" fill="#FFD43B"/></svg></div><span>motoringcentral<i>.co.uk</i></span></div>
</body></html>`;
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1200,height:630},deviceScaleFactor:1});await p.setContent(html,{waitUntil:'load'});await p.waitForTimeout(400);
const r=await p.evaluate(()=>[...document.querySelectorAll('.g div')].map(d=>d.scrollWidth>d.clientWidth).filter(Boolean).length);console.log('overflowing boxes',r);
await p.screenshot({path:__dirname+'/og-network.jpg',type:'jpeg',quality:93});await b.close()})();
