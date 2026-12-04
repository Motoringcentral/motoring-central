/* TMC Admin phone app (TMC-UPD-20261204-C): the screens. One screen of tiles for what is waiting; tap a tile for the
   list; tap an item to see everything about it, with big Approve and Reject buttons. Nothing is kept on the phone:
   every screen asks the database afresh. Uses window.TMCA from admin/index.html. */
(function(){'use strict';
var A=window.TMCA,V=A.VIEWS,E=A.E,money=A.money,when=A.when,day=A.day,toast=A.toast,bar=A.bar,setTitle=A.setTitle,loading=A.loading,rpc=A.rpc,errText=A.errText;
function sb(){return A.sb()}
function me(){return A.me()}
function owner(){var m=me();return !!(m&&m.level==='owner')}
function q(p){return p.then(function(r){if(r.error)throw r.error;return r})}
function app(){return document.getElementById('app')}
function stale(g){return g!==A.gen()}
function fail(g,e){if(!stale(g))app().innerHTML='<p class="empty">'+E(errText(e))+'</p><button class="btn ghost" type="button" onclick="location.reload()">Try again</button>'}
function tel(n){n=String(n||'').trim();return n?'<a href="tel:'+E(n.replace(/[^\d+]/g,''))+'">'+E(n)+'</a>':''}
function mail(m){m=String(m||'').trim();return m?'<a href="mailto:'+E(m)+'">'+E(m)+'</a>':''}
function dl(rows){var h='';rows.forEach(function(r){if(r[1]!==''&&r[1]!=null&&r[1]!==false)h+='<dt>'+E(r[0])+'</dt><dd>'+(r[2]?r[1]:E(r[1]))+'</dd>'});return h?'<dl>'+h+'</dl>':''}
function go(h){location.hash=h}
function today(){var d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')}
function nice(k){return String(k).replace(/([a-z])([A-Z])/g,'$1 $2').replace(/[_-]+/g,' ').replace(/^./,function(c){return c.toUpperCase()})}
function safeImg(u){u=String(u||'');return /^https:\/\//.test(u)||/^data:image\/(png|jpe?g|webp|gif);base64,[A-Za-z0-9+/=]+$/.test(u)?u:''}

/* ---------- a sheet that asks for a reason (with ready-made ones to tap) ---------- */
function reasonSheet(o){return new Promise(function(res,rej){var d=document.createElement('div');d.className='sheet';
 d.innerHTML='<div role="dialog" aria-modal="true" aria-labelledby="rs-h"><h2 id="rs-h">'+E(o.title)+'</h2>'+(o.intro?'<p class="note">'+E(o.intro)+'</p>':'')+
  '<div class="chips" role="group" aria-label="Reasons">'+o.reasons.map(function(r,i){return '<button type="button" aria-pressed="false" data-r="'+i+'">'+E(r)+'</button>'}).join('')+'</div>'+
  '<label class="f" for="rs-n">'+E(o.noteLabel||'A short note (optional)')+'</label><textarea id="rs-n" maxlength="500"></textarea><p class="err" id="rs-e" role="alert"></p>'+
  '<button class="btn '+(o.cls||'no')+'" type="button" id="rs-go">'+E(o.button)+'</button><button class="btn ghost" type="button" id="rs-x">Cancel</button></div>';
 document.body.appendChild(d);var pick='';
 [].forEach.call(d.querySelectorAll('[data-r]'),function(b){b.onclick=function(){[].forEach.call(d.querySelectorAll('[data-r]'),function(x){x.setAttribute('aria-pressed','false')});b.setAttribute('aria-pressed','true');pick=o.reasons[+b.getAttribute('data-r')]}});
 d.querySelector('#rs-x').onclick=function(){d.remove();rej(new Error('cancel'))};
 d.querySelector('#rs-go').onclick=function(){var n=d.querySelector('#rs-n').value.trim(),er=d.querySelector('#rs-e');
  if(!pick&&o.reasons.length){er.textContent='Tap a reason first.';return}
  if(o.needNote&&n.length<(o.minNote||3)){er.textContent='Please add a short note.';return}
  if(pick==='Other'&&n.length<3){er.textContent='Please say what the reason is.';return}
  d.remove();res({reason:pick,note:n})}})}
function confirmSheet(title,text,button,cls){return new Promise(function(res,rej){var d=document.createElement('div');d.className='sheet';
 d.innerHTML='<div role="dialog" aria-modal="true" aria-labelledby="cs-h"><h2 id="cs-h">'+E(title)+'</h2><p>'+E(text)+'</p><button class="btn '+(cls||'')+'" type="button" id="cs-go">'+E(button)+'</button><button class="btn ghost" type="button" id="cs-x">Cancel</button></div>';
 document.body.appendChild(d);d.querySelector('#cs-x').onclick=function(){d.remove();rej(new Error('cancel'))};d.querySelector('#cs-go').onclick=function(){d.remove();res()}})}
/* runs an action from a bottom-bar button: the buttons are disabled while it runs */
function act(p,okMsg,next){var bs=document.querySelectorAll('.bar .btn');[].forEach.call(bs,function(b){b.disabled=true});
 return p.then(function(){toast(okMsg);if(next)go(next)},function(e){[].forEach.call(bs,function(b){b.disabled=false});if(e&&e.message==='cancel')return;toast(errText(e),true)})}

/* ---------- what is waiting: the counts ---------- */
function counts(){var S=sb();return Promise.all([
  rpc('staff_counts').catch(function(){return {}}),
  S.from('partners').select('id',{count:'exact',head:true}).eq('status','pending').then(function(r){return r.error?null:r.count}),
  S.from('adverts').select('id',{count:'exact',head:true}).eq('status','pending').then(function(r){return r.error?null:r.count}),
  S.from('advert_reports').select('id',{count:'exact',head:true}).eq('status','open').then(function(r){return r.error?null:r.count}),
  S.from('partners').select('id',{count:'exact',head:true}).not('pay_failed_at','is',null).eq('status','approved').then(function(r){return r.error?null:r.count})
 ]).then(function(r){var C=r[0]||{};return {
  apps:r[1]||0,
  biz:(+C.business||0)+(+C.business_topups||0),
  money:(+C.refunds||0)+(+C.payments_unused||0)+(r[4]||0),
  msgs:(+C.messages||0)+(+C.complaints||0),
  ads:(r[2]||0)+(r[3]||0),
  late:+C.complaints_late||0,demos:+C.demos||0}})}
var TILES=[['apps','Applications to approve','Partners and dealers'],['biz','Business accounts','To approve'],['money','Refunds and payment problems',''],['msgs','Call-backs and enquiries',''],['ads','Adverts to check','New and reported']];
V.home=function(){var g=loading('What is waiting',false);counts().then(function(c){if(stale(g))return;var n=0;TILES.forEach(function(t){n+=c[t[0]]});
 app().innerHTML='<p class="need">'+(n?(n===1?'1 thing is':n+' things are')+' waiting for you.':'All clear. Nothing is waiting.')+'</p><div class="tiles">'+
  TILES.map(function(t){var k=c[t[0]];return '<button type="button" class="tile'+(k?' hot':' z')+'" data-go="list/'+t[0]+'"><b>'+k+'</b><span>'+E(t[1])+(t[2]?'<small class="note">'+E(t[2])+'</small>':'')+'</span></button>'}).join('')+
  '<button type="button" class="tile wide z" data-go="more"><span>Menu: everything else, devices, sign out</span></button></div>'+
  (c.late?'<p class="card" style="margin-top:12px;border-color:#b3261e"><b>'+c.late+' complaint'+(c.late===1?' is':'s are')+' past the reply date.</b> See Call-backs and enquiries.</p>':'')+
  (c.demos?'<p class="note" style="margin-top:12px">'+c.demos+' demo request'+(c.demos===1?'':'s')+' waiting: Menu, Everything else, Partners, Demo requests.</p>':'')+
  '<button class="btn ghost" type="button" id="again" style="margin-top:16px">Check again</button>';
 document.getElementById('again').onclick=function(){V.home()};
 [].forEach.call(app().querySelectorAll('[data-go]'),function(b){b.onclick=function(){go(b.getAttribute('data-go'))}})},function(e){fail(g,e)})};

/* ---------- lists ---------- */
var LIST={
 apps:{t:'Applications',load:function(){return q(sb().from('partners').select('id,name,role,sub,town,submitted_at,created_at,review').eq('status','pending').order('submitted_at',{ascending:true}).limit(200)).then(function(r){
  return (r.data||[]).map(function(p){var rec=p.review&&p.review.rec;return {h:'app/'+p.id,b:p.name||'(no name)',s:roleName(p)+(p.town?', '+p.town:''),w:'Sent '+when(p.submitted_at||p.created_at),tag:rec?'Recommended: '+(rec.choice==='approve'?'approve':'reject'):''}})})},
  empty:'No applications are waiting.'},
 biz:{t:'Business accounts',load:function(){return rpc('staff_biz_accounts').then(function(d){d=d||{};var L=(d.accounts||[]).filter(function(a){return a.status==='pending'}).map(function(a){return {h:'biz/'+a.id,b:a.name||a.ref,s:(a.kind?nice(a.kind)+', ':'')+(a.fleet_size?a.fleet_size+' vehicles':''),w:'Applied '+when(a.created_at),tag:'Waiting for approval'}});
  (d.topups||[]).forEach(function(t){L.push({h:'@biz',b:money(t.amount)+' top-up by bank transfer',s:(t.account_ref||'')+(t.ref?', ref '+t.ref:''),w:'Sent '+when(t.created_at),tag:'Check the bank, then credit it'})});return L})},
  empty:'No business accounts are waiting.'},
 money:{t:'Refunds and payments',load:function(){return Promise.all([rpc('staff_bookings',{p_group:'refunds'}),rpc('staff_payments'),q(sb().from('partners').select('id,name,role,pay_failed_at,pay_failed_reason').not('pay_failed_at','is',null).eq('status','approved').limit(100))]).then(function(r){var L=[];
  (r[0]||[]).filter(function(b){return b.refund_status==='due'}).forEach(function(b){L.push({h:'refund/'+b.id,b:'Refund '+money(b.refund_amount)+' to '+(b.customer_name||'customer'),s:b.kind+(b.cancel_reason?': '+b.cancel_reason:''),w:'Cancelled '+when(b.cancelled_at||b.made_at),tag:'Refund due'})});
  var hr=Date.now()-36e5;(r[1]||[]).filter(function(p){return p.status==='paid'&&+p.left>0&&new Date(p.paid_at).getTime()<hr}).forEach(function(p){L.push({h:'pay/'+p.ref,b:money(p.left)+' paid but not used',s:(p.descr||p.kind||'')+(p.email?', '+p.email:''),w:'Paid '+when(p.paid_at),tag:p.test?'Test payment':'Paid, not used'})});
  (r[2].data||[]).forEach(function(g){L.push({h:'payfail/'+g.id,b:(g.name||'Partner')+': payment failed',s:g.pay_failed_reason||'',w:when(g.pay_failed_at),tag:'Subscription payment failed'})});return L})},
  empty:'No refunds or payment problems.'},
 msgs:{t:'Call-backs and enquiries',load:function(){return Promise.all([rpc('staff_contact',{p_kind:'complaint'}),rpc('staff_contact',{p_kind:'message'})]).then(function(r){var open=function(m){return /^(new|in_progress|escalated)$/.test(m.status)};
  return (r[0]||[]).filter(open).map(function(m){return msgRow(m,true)}).concat((r[1]||[]).filter(open).map(function(m){return msgRow(m,false)}))})},
  empty:'No call-backs or enquiries are waiting.'},
 ads:{t:'Adverts to check',load:function(){return Promise.all([q(sb().from('adverts').select('id,kind,data,created_at,mot_wait').eq('status','pending').order('created_at',{ascending:true}).limit(100)),q(sb().from('advert_reports').select('id,advert_id,reason,created_at,adverts(id,kind,status,data)').eq('status','open').order('created_at',{ascending:true}).limit(100))]).then(function(r){
  var L=(r[0].data||[]).map(function(a){return {h:'ad/'+a.id,b:adName(a),s:(a.data&&a.data.price?money(a.data.price)+', ':'')+(a.data&&a.data['private']?'private seller':'dealer'),w:'Sent '+when(a.created_at),tag:a.mot_wait?'Waiting for the MOT check':'New advert'}});
  (r[1].data||[]).forEach(function(x){L.push({h:'report/'+x.id,b:adName(x.adverts||{}),s:'Reported: '+(x.reason||''),w:when(x.created_at),tag:'Reported'})});return L})},
  empty:'No adverts are waiting.'}};
function msgRow(m,comp){var cb=/call ?back/i.test(m.topic||'');return {h:'msg/'+m.id,b:(cb?'Call back: ':comp?'Complaint: ':'')+(m.name||'Someone'),s:m.topic||m.about||'',w:when(m.created_at)+(comp&&m.respond_by?', reply by '+new Date(m.respond_by).toLocaleDateString('en-GB',{day:'numeric',month:'short'}):''),tag:m.status==='new'?'New':m.status==='escalated'?'Owner to review':'Being looked at'}}
function adName(a){var d=a.data||{};return [d.year,d.make,d.model].filter(Boolean).join(' ')||(a.kind==='vans'?'Van':'Car')}
var ROLES={dealer:'Car or van dealer',valeter:'Valeter',bodyshop:'Body shop',mot:'MOT station',recovery:'Recovery',instructor:'Driving instructor',tyres:'Tyre fitter',carwash:'Hand car wash',autoelec:'Auto electrician',locksmith:'Auto locksmith',mobile:'Mobile mechanic',garage:'Garage',evcharge:'EV charging'};
function roleName(p){return (ROLES[p.role]||nice(p.role||'Partner'))+(p.sub&&p.sub!==p.role?' ('+nice(p.sub)+')':'')}
V.list=function(a){var L=LIST[a[0]];if(!L){go('home');return}var g=loading(L.t,true);L.load().then(function(items){if(stale(g))return;
 app().innerHTML='<h2>'+E(L.t)+' <span class="pill '+(items.length?'warn':'ok')+'">'+items.length+'</span></h2>'+(items.length?items.map(function(x,i){return '<button type="button" class="row" data-i="'+i+'"><b>'+E(x.b)+'</b><small>'+E(x.s)+'</small><small>'+E(x.w)+'</small>'+(x.tag?'<span class="tag">'+E(x.tag)+'</span>':'')+'</button>'}).join(''):'<p class="empty">'+E(L.empty)+'</p>');
 [].forEach.call(app().querySelectorAll('[data-i]'),function(b){b.onclick=function(){var x=items[+b.getAttribute('data-i')];if(x.h==='@biz'){try{sessionStorage.setItem('tmc_app','1')}catch(e){}location.href='/business.html#staff';return}go(x.h)}})},function(e){fail(g,e)})};

/* ---------- documents: full screen, pinch to zoom ---------- */
var DOCS={};
function docBtn(d){DOCS[d.path]=d;var nm={1:'Trade insurance',2:'Public liability insurance',3:'Photo ID'}[d.slot]||d.name||'Document';var exp=d.expires&&d.expires<today();
 return '<button type="button" class="doc" data-doc="'+E(d.path)+'">&#128196; '+E(nm)+(d.id_type?' ('+E(d.id_type)+')':'')+'<em>'+(d.expires?(exp?'<span class="pill bad">Expired</span>':'Expires '+E(new Date(d.expires+'T12:00:00').toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric'}))):'Open')+'</em></button>'}
function bindDocs(){[].forEach.call(app().querySelectorAll('[data-doc]'),function(b){b.onclick=function(){go('doc/'+encodeURIComponent(b.getAttribute('data-doc')))}})}
var PDF=null;function pdfjs(){if(!PDF)PDF=import('/vendor/pdfjs/pdf.min.mjs').then(function(m){m.GlobalWorkerOptions.workerSrc='/vendor/pdfjs/pdf.worker.min.mjs';return m});PDF.catch(function(){PDF=null});return PDF}
V.doc=function(a){var path=a[0]||'',d=DOCS[path]||{},g=loading('Document',true);
 q(sb().storage.from('partner-docs').createSignedUrl(path,600)).then(function(r){if(stale(g))return;var url=r.data.signedUrl,mime=String(d.mime||'').toLowerCase(),isPdf=mime==='application/pdf'||/\.pdf$/i.test(path),isImg=/^image\/(jpeg|png|gif|webp)$/.test(mime)||/\.(jpe?g|png|gif|webp)$/i.test(path);
  var head='<p class="note" style="margin:0 0 8px">Pinch with two fingers to zoom in. '+(d.file_name?E(d.file_name)+'. ':'')+'</p>';
  if(isImg){app().innerHTML=head+'<img src="'+E(url)+'" alt="The uploaded document" style="width:100%;height:auto;display:block;border-radius:8px;background:#fff">';return}
  if(isPdf){app().innerHTML=head+'<div id="pdfp"><p class="center"><span class="spin"></span> Opening the PDF…</p></div>';
   return pdfjs().then(function(lib){return lib.getDocument({url:url,isEvalSupported:false,enableScripting:false}).promise}).then(function(pdf){if(stale(g))return;var box=document.getElementById('pdfp');box.innerHTML='';var n=Math.min(pdf.numPages,20),chain=Promise.resolve();
    for(var i=1;i<=n;i++)(function(i){chain=chain.then(function(){if(stale(g))return;return pdf.getPage(i).then(function(pg){var w=Math.min(app().clientWidth||360,700),v1=pg.getViewport({scale:1}),sc=w/v1.width,dpr=Math.min(3,(window.devicePixelRatio||1)*1.5),v=pg.getViewport({scale:sc*dpr}),c=document.createElement('canvas');
     c.width=Math.floor(v.width);c.height=Math.floor(v.height);c.style.cssText='width:100%;height:auto;display:block;background:#fff;margin:0 0 10px;border-radius:6px';box.appendChild(c);return pg.render({canvasContext:c.getContext('2d'),viewport:v}).promise})})})(i);
    return chain.then(function(){if(pdf.numPages>n)box.insertAdjacentHTML('beforeend','<p class="note">Only the first 20 pages are shown here.</p>')})}).catch(function(){if(stale(g))return;var box=document.getElementById('pdfp');if(box)box.innerHTML='<p class="empty">This PDF could not be shown here.</p><a class="btn" href="'+E(url)+'" target="_blank" rel="noopener">Open it in the browser</a>'})}
  app().innerHTML=head+'<p class="empty">This kind of file (for example an iPhone HEIC photo) cannot be shown here.</p><a class="btn" href="'+E(url)+'" target="_blank" rel="noopener">Open or download it</a>'},function(e){fail(g,e)})};

/* ---------- the insurance reader's summary (TMC-UPD-20261204-A), shown above the document ---------- */
var DT={trade_insurance:'Trade insurance',public_liability:'Public liability insurance',combined_trade_and_public_liability:'Trade and public liability (one certificate)',other_insurance:'A different kind of insurance',not_insurance:'Not an insurance document',unreadable:'Could not read it'};
function dd(s){return /^\d{4}-\d{2}-\d{2}$/.test(s||'')?new Date(s+'T12:00:00').toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric'}):(s||'could not read')}
function aiBox(c){if(!c)return '';var R=c.result||{},rs=c.reasons||[];
 return '<div class="aick '+E(c.verdict)+'"><b>'+(c.verdict==='fine'?'&#10003; Looks fine':c.verdict==='check'?'&#9888; Check this':'&#9888; Could not read it automatically')+'</b>'+
  (rs.length?'<ul>'+rs.map(function(x){return '<li>'+E(x)+'</li>'}).join('')+'</ul>':'')+
  (R.doc_type?dl([['Document found',DT[R.doc_type]||R.doc_type],['Name on the policy',(R.policy_holder||'could not read')+(R.name_match==='yes'?' (matches)':R.name_match==='no'?' (does not match)':' (check it)')],['Insurer',R.insurer],['Policy number',R.policy_number],['Starts',dd(R.start_date)],['Expires',dd(R.expiry_date)],['Public liability cover',R.pl_cover&&R.pl_cover!=='not shown'?R.pl_cover:'']]):'')+
  '<small class="note">Read automatically '+E(when(c.created_at))+'. It never approves or rejects: that is your decision.</small></div>'}

/* ---------- one application ---------- */
var CK=['Documents are clear and look genuine','Insured name matches the applicant','Both certificates are in date','Cover level meets our minimum','Photo ID matches the applicant and is in date'];
var REJ=['Document unclear or unreadable','Certificate expired','Name does not match','Cover level too low','Photo ID does not match the applicant','Photo ID unclear or expired','Other'];
V.app=function(a){var id=a[0],g=loading('Application',true),S=sb();
 Promise.all([q(S.from('partners').select('*').eq('id',id).maybeSingle()),q(S.from('partner_documents').select('*').eq('partner_id',id).order('slot')),S.from('document_checks').select('path,slot,verdict,reasons,result,created_at').eq('partner_id',id).order('created_at',{ascending:false}).then(function(r){return r.error?[]:r.data||[]},function(){return []}),S.from('app_settings').select('value').eq('key','ai').maybeSingle().then(function(r){return !!(r&&r.data&&r.data.value&&r.data.value.reader===true)},function(){return false})]).then(function(r){if(stale(g))return;var p=r[0].data;if(!p){app().innerHTML='<p class="empty">This application was not found.</p>';return}
  var docs=r[1].data||[],ck={};if(r[3])r[2].forEach(function(c){if(!ck[c.path])ck[c.path]=c});var rev=p.review||{},det=p.details||{},done=p.status!=='pending',expired=docs.some(function(d){return d.expires&&d.expires<today()});
  var extra=Object.keys(det).filter(function(k){var v=det[k];return (typeof v==='string'&&v.length&&v.length<300&&!/^(data:|https?:)/.test(v))||typeof v==='number'||typeof v==='boolean'}).map(function(k){var v=det[k];return [nice(k),v===true?'Yes':v===false?'No':String(v)]});
  setTitle(p.name||'Application',true);
  app().innerHTML='<h2>'+E(p.name||'(no name)')+'</h2><p><span class="pill '+(done?'ok':'warn')+'">'+E(done?nice(p.status):'Waiting for a decision')+'</span></p>'+
   '<div class="card">'+dl([['Type of business',roleName(p)],['Town',p.town],['Base postcode',p.base_pc],['Phone',tel(p.phone),1],['Email',mail(p.email),1],['Website',p.website],['Plan',p.plan?nice(p.plan):''],['How they found us',p.source],['Sent',day(p.submitted_at||p.created_at)],['MOT terms agreed',p.mot_agreed?'Yes':'']])+'</div>'+
   (extra.length?'<h3>More details</h3><div class="card">'+dl(extra)+'</div>':'')+
   '<h3>Documents</h3>'+(docs.length?docs.map(function(d){return (d.slot===1||d.slot===2?aiBox(ck[d.path]):'')+docBtn(d)}).join(''):'<p class="note">No documents uploaded.</p>')+
   (expired?'<p class="card" style="border-color:#b3261e"><b>A document has expired.</b> It cannot be approved until they upload an in-date one.</p>':'')+
   (rev.rec?'<div class="card"><b>Recommendation from '+E(rev.rec.by||'a reviewer')+':</b> '+E(rev.rec.choice==='approve'?'approve':'reject')+(rev.rec.note?'. '+E(rev.rec.note):'')+'</div>':'')+
   (done?'':'<h3>Before you approve, check</h3><div class="card">'+CK.map(function(c,i){return '<label style="display:flex;gap:12px;align-items:flex-start;padding:8px 0;font-weight:600"><input type="checkbox" data-ck="'+i+'" style="width:26px;height:26px;flex:none"'+(rev.ck&&rev.ck[i]?' checked':'')+'> '+E(c)+'</label>'}).join('')+'</div>')+
   (owner()?'':'<p class="note">Only an owner can approve or reject. You can send your recommendation.</p>');
  bindDocs();if(done)return;
  function ticks(){return CK.map(function(_,i){var x=app().querySelector('[data-ck="'+i+'"]');return x&&x.checked?1:0})}
  function save(fields,msg){return act(q(sb().from('partners').update(fields).eq('id',id).select('id')).then(function(r){if(!r.data||!r.data.length)throw new Error('not saved')}),msg,'list/apps')}
  bar('<button class="btn no" type="button" id="rj">'+(owner()?'Reject':'Recommend reject')+'</button><button class="btn ok" type="button" id="ap">'+(owner()?'Approve':'Recommend approve')+'</button>');
  document.getElementById('ap').onclick=function(){var t=ticks();if(t.indexOf(0)>-1){toast('Tick all five checks first.',true);return}if(expired){toast('A document has expired, so this cannot be approved.',true);return}
   var nr=Object.assign({},rev,{ck:t});if(owner()){confirmSheet('Approve '+(p.name||'this application')+'?','They will get an email to say they are approved.','Approve','ok').then(function(){nr.reject=null;save({status:'approved',review:nr},'Approved.')},function(){})}
   else{nr.rec={choice:'approve',note:'',by:(me()||{}).name||'Reviewer',t:Date.now()};save({review:nr},'Your recommendation is saved.')}};
  document.getElementById('rj').onclick=function(){reasonSheet({title:owner()?'Why are you rejecting it?':'Why should it be rejected?',intro:owner()?'They get an email with this reason, so they can fix it and send it back.':'',reasons:REJ,button:owner()?'Reject':'Send recommendation',noteLabel:'A short note for them (optional)'}).then(function(x){var nr=Object.assign({},rev,{ck:ticks()});
   if(owner()){nr.reject={reason:x.reason,note:x.note};save({status:'rejected',review:nr},'Rejected. They have been emailed.')}else{nr.rec={choice:'reject',note:x.reason+(x.note?': '+x.note:''),by:(me()||{}).name||'Reviewer',t:Date.now()};save({review:nr},'Your recommendation is saved.')}},function(){})}},function(e){fail(g,e)})};

/* ---------- one business account ---------- */
var BZ=['Company details do not check out','Not a business','Duplicate account','Other'];
V.biz=function(a){var id=a[0],g=loading('Business account',true);rpc('staff_biz_accounts').then(function(d){if(stale(g))return;var x=((d&&d.accounts)||[]).filter(function(y){return y.id===id})[0];if(!x){app().innerHTML='<p class="empty">This account was not found.</p>';return}
 setTitle(x.name||'Business account',true);
 app().innerHTML='<h2>'+E(x.name||x.ref)+'</h2><p><span class="pill '+(x.status==='pending'?'warn':'ok')+'">'+E(x.status==='pending'?'Waiting for approval':nice(x.status))+'</span></p><div class="card">'+
  dl([['Reference',x.ref],['Type',x.kind?nice(x.kind):''],['Company number',x.company_no],['VAT number',x.vat_no],['Billing email',mail(x.billing_email),1],['Phone',tel(x.phone),1],['Address',[x.address,x.postcode].filter(Boolean).join(', ')],['Fleet size',x.fleet_size],['Applied',day(x.created_at)],['Note',x.review_note]])+'</div>'+
  (x.company_no?'<p class="note">Check the company on Companies House before you approve.</p>':'')+(owner()?'':'<p class="note">Only an owner can approve or decline.</p>');
 if(x.status!=='pending'||!owner())return;
 bar('<button class="btn no" type="button" id="rj">Decline</button><button class="btn ok" type="button" id="ap">Approve</button>');
 document.getElementById('ap').onclick=function(){confirmSheet('Approve '+(x.name||'this account')+'?','Their team gets an email and can start booking.','Approve','ok').then(function(){act(rpc('staff_biz_review',{p_account:id,p_action:'approve',p_note:''}),'Approved.','list/biz')},function(){})};
 document.getElementById('rj').onclick=function(){reasonSheet({title:'Why are you declining it?',intro:'Their team gets an email with this reason.',reasons:BZ,button:'Decline',needNote:true,minNote:3,noteLabel:'A short note for them'}).then(function(r){act(rpc('staff_biz_review',{p_account:id,p_action:'decline',p_note:(r.reason&&r.reason!=='Other'?r.reason+'. ':'')+r.note}),'Declined. They have been emailed.','list/biz')},function(){})}},function(e){fail(g,e)})};

/* ---------- refunds and payments ---------- */
var PAYERR={not_owner:'Only an owner can send refunds.',nothing_left:'There is nothing left to refund.',check_stripe:'Check this one in Stripe first.',no_card_payment:'This was not paid by card here, so refund it another way.',refund_too_big:'That is more than was paid.',already_refunded:'This has already been refunded.',card_payments_off:'Card payments are not switched on yet.',recheck_needed:'Please enter your password again and try once more.',stripe_refused:'Stripe did not accept the refund.'};
function payErr(e){var j=e&&e.data;var c=j&&(j.error||j.code);return PAYERR[c]?PAYERR[c]+(j.why?' ('+j.why+')':''):errText(e)}
function refundCall(body){return A.fn('pay-refund',body).then(function(r){if(!r||!r.ok){var e=new Error((r&&r.error)||'failed');e.data=r;throw e}return r})}
V.refund=function(a){var id=a[0],g=loading('Refund due',true);rpc('staff_bookings',{p_group:'refunds'}).then(function(L){if(stale(g))return;var b=(L||[]).filter(function(x){return x.id===id})[0];if(!b){app().innerHTML='<p class="empty">This refund was not found. It may already be done.</p>';return}
 app().innerHTML='<h2>Refund '+money(b.refund_amount)+'</h2><p><span class="pill '+(b.refund_status==='due'?'warn':'ok')+'">'+E(b.refund_status==='due'?'Refund due':'Refunded')+'</span></p><div class="card">'+
  dl([['Customer',b.customer_name],['Phone',tel(b.customer_phone),1],['Email',mail(b.customer_email),1],['Booking',b.kind+(b.summary?': '+b.summary:'')],['Booked',day(b.made_at)],['Price',money(b.price_total)],['Cancelled',day(b.cancelled_at)],['Reason',b.cancel_reason],['Partner',b.partner_name]])+'</div>'+
  (owner()?'<p class="note">Refund to the card sends the money back through Stripe. Only use “I refunded it another way” if you already paid it back yourself.</p>':'<p class="note">Only an owner can send refunds.</p>');
 if(b.refund_status!=='due'||!owner())return;
 bar('<button class="btn ghost" type="button" id="hand">I refunded it another way</button><button class="btn ok" type="button" id="card">Refund to the card</button>');
 document.getElementById('card').onclick=function(){confirmSheet('Refund '+money(b.refund_amount)+'?','The money goes back to the card they paid with. It usually shows within 5 to 10 days.','Refund to the card','ok').then(function(){
  var bs=document.querySelectorAll('.bar .btn');[].forEach.call(bs,function(x){x.disabled=true});refundCall({booking:id}).then(function(r){toast('Refunded '+money(r.amount)+(r.test?' (test payment)':'')+'.');go('list/money')},function(e){[].forEach.call(bs,function(x){x.disabled=false});toast(payErr(e),true)})},function(){})};
 document.getElementById('hand').onclick=function(){confirmSheet('Mark as refunded?','Only do this if you have already paid it back another way, such as a bank transfer.','Mark as refunded','').then(function(){act(rpc('staff_mark_refunded',{p_booking:id}),'Marked as refunded.','list/money')},function(){})}},function(e){fail(g,e)})};
V.pay=function(a){var ref=a[0],g=loading('Payment',true);rpc('staff_payments').then(function(L){if(stale(g))return;var p=(L||[]).filter(function(x){return x.ref===ref})[0];if(!p){app().innerHTML='<p class="empty">This payment was not found.</p>';return}
 app().innerHTML='<h2>'+money(p.left)+' paid but not used</h2><div class="card">'+dl([['Reference',p.ref],['For',p.descr||p.kind],['Paid',money(p.amount)+' on '+day(p.paid_at)],['Used',money(p.spent)],['Already refunded',+p.refunded?money(p.refunded):''],['Customer email',mail(p.email),1],['Test payment',p.test?'Yes':'']])+'</div>'+
  '<p class="note">Someone paid but the booking was not finished. Contact them first if you can; they may still want to book.</p>';
 if(!owner()||!(+p.left>0))return;
 bar('<button class="btn ok" type="button" id="card">Refund '+money(p.left)+' to the card</button>');
 document.getElementById('card').onclick=function(){confirmSheet('Refund '+money(p.left)+'?','The money goes back to the card they paid with.','Refund to the card','ok').then(function(){var bs=document.querySelectorAll('.bar .btn');[].forEach.call(bs,function(x){x.disabled=true});
  refundCall({ref:ref}).then(function(r){toast('Refunded '+money(r.amount)+(r.test?' (test payment)':'')+'.');go('list/money')},function(e){[].forEach.call(bs,function(x){x.disabled=false});toast(payErr(e),true)})},function(){})}},function(e){fail(g,e)})};
V.payfail=function(a){var id=a[0],g=loading('Payment failed',true);q(sb().from('partners').select('id,name,role,email,phone,pay_failed_at,pay_failed_reason,plan').eq('id',id).maybeSingle()).then(function(r){if(stale(g))return;var p=r.data;if(!p){app().innerHTML='<p class="empty">Not found.</p>';return}
 app().innerHTML='<h2>'+E(p.name)+'</h2><div class="card">'+dl([['Problem','Their subscription payment failed'],['When',day(p.pay_failed_at)],['Reason',p.pay_failed_reason],['Plan',p.plan?nice(p.plan):''],['Phone',tel(p.phone),1],['Email',mail(p.email),1]])+'</div><p class="note">They have been emailed to update their card. If it carries on failing, call them.</p>'},function(e){fail(g,e)})};

/* ---------- one call-back or enquiry ---------- */
V.msg=function(a){var id=+a[0],g=loading('Message',true);Promise.all([rpc('staff_contact',{p_kind:'complaint'}),rpc('staff_contact',{p_kind:'message'})]).then(function(r){if(stale(g))return;var m=(r[0]||[]).concat(r[1]||[]).filter(function(x){return +x.id===id})[0];if(!m){app().innerHTML='<p class="empty">This message was not found.</p>';return}
 var comp=m.kind==='complaint',open=/^(new|in_progress|escalated)$/.test(m.status);
 app().innerHTML='<h2>'+E((comp?'Complaint from ':'')+(m.name||'Someone'))+'</h2><p><span class="pill '+(open?'warn':'ok')+'">'+E({new:'New',in_progress:'Being looked at',escalated:'Owner to review',responded:'Answered',closed:'Done'}[m.status]||m.status)+'</span></p>'+
  '<div class="card">'+dl([['Phone',tel(m.phone),1],['Email',mail(m.email),1],['About',m.topic||m.about],['Reference',m.reference||m.ref],['Sent',day(m.created_at)],['Reply by',comp&&m.respond_by?new Date(m.respond_by).toLocaleDateString('en-GB',{day:'numeric',month:'long'}):'']])+'</div>'+
  '<h3>Their message</h3><div class="card" style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(m.message||'')+'</div>'+
  (m.history&&m.history.length?'<h3>What has happened</h3><div class="card">'+m.history.slice(-6).map(function(h){return '<p style="margin:0 0 6px"><small class="note">'+E(when(h.at))+(h.by?', '+E(h.by):'')+'</small>'+E(h.what)+'</p>'}).join('')+'</div>':'')+
  (m.phone?'<p><a class="btn ghost" href="tel:'+E(String(m.phone).replace(/[^\d+]/g,''))+'">Call '+E(m.phone)+'</a></p>':'');
 if(!open)return;
 bar((m.status!=='in_progress'?'<button class="btn ghost" type="button" id="wk">Working on it</button>':'')+'<button class="btn ok" type="button" id="dn">Done</button>');
 var wk=document.getElementById('wk');if(wk)wk.onclick=function(){act(rpc('staff_contact_set',{p_id:id,p_status:'in_progress',p_note:''}),'Marked as being looked at.','list/msgs')};
 document.getElementById('dn').onclick=function(){reasonSheet({title:'Mark it as done',intro:comp?'For a complaint, say what you did. It is kept on the record.':'',reasons:comp?[]:['Called them back','Emailed them','Sorted','Not needed'],button:'Mark as done',cls:'ok',needNote:comp,minNote:5,noteLabel:comp?'What was the outcome?':'A short note (optional)'}).then(function(x){
  act(rpc('staff_contact_set',{p_id:id,p_status:'closed',p_note:[x.reason,x.note].filter(Boolean).join('. ')}),'Marked as done.','list/msgs')},function(){})}},function(e){fail(g,e)})};

/* ---------- adverts ---------- */
var WHY=['Photos missing or unsuitable','Price looks wrong','Description breaks our advert rules','Details do not match the vehicle','Contact details or links in the description','Suspected scam','Other'];
function adHtml(a,chk){var d=a.data||{},ph=(d.photos||[]).map(safeImg).filter(Boolean).slice(0,8),c=chk&&chk.summary||{};
 return (ph.length?ph.map(function(u){return '<img src="'+E(u)+'" alt="" style="width:100%;height:auto;border-radius:10px;margin:0 0 8px;display:block" loading="lazy">'}).join(''):'<p class="note">No photos.</p>')+
  '<div class="card">'+dl([['Price',d.price?money(d.price)+(d.vat?' plus VAT':''):''],['Registration',d.reg],['Year',d.year],['Make and model',[d.make,d.model,d.variant].filter(Boolean).join(' ')],['Mileage',d.miles?Number(d.miles).toLocaleString('en-GB')+' miles':''],['Fuel',d.fuel],['Gearbox',d.gear],['Colour',d.col],['Seller',d['private']?'Private seller':(d.dealer||'Dealer')],['Phone',tel(d.phone),1],['Town',d.town],
   ['History check',chk?(chk.status==='done'?(c.writeoff&&c.writeoff.found?'Insurance write-off'+(c.writeoff.cat?', Category '+c.writeoff.cat:''):'No write-off found')+(c.finance&&c.finance.found?'; outstanding finance':'')+(c.stolen&&c.stolen.found?'; reported stolen':''):nice(chk.status||'')):'']])+'</div>'+
  (d.desc?'<h3>Description</h3><div class="card" style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(d.desc)+'</div>':'')}
V.ad=function(a){var id=a[0],g=loading('Advert',true);q(sb().from('adverts').select('id,owner_id,kind,data,status,created_at,mot_wait,vehicle_checks(status,summary)').eq('id',id).maybeSingle()).then(function(r){if(stale(g))return;var x=r.data;if(!x){app().innerHTML='<p class="empty">This advert was not found.</p>';return}
 var chk=Array.isArray(x.vehicle_checks)?x.vehicle_checks[0]:x.vehicle_checks;setTitle(adName(x),true);
 app().innerHTML='<h2>'+E(adName(x))+'</h2><p><span class="pill '+(x.status==='pending'?'warn':'ok')+'">'+E(x.status==='pending'?'Waiting for approval':nice(x.status))+'</span>'+(x.mot_wait?' <span class="pill warn">Waiting for the MOT check</span>':'')+'</p>'+adHtml(x,chk);
 if(x.status!=='pending')return;
 bar('<button class="btn no" type="button" id="rj">Decline</button><button class="btn ok" type="button" id="ap">Approve</button>');
 document.getElementById('ap').onclick=function(){act(q(sb().from('adverts').update({status:'live'}).eq('id',id).eq('status','pending').select('id')).then(function(r){if(!r.data||!r.data.length)throw new Error('not saved')}),'Approved. The advert is live.','list/ads')};
 document.getElementById('rj').onclick=function(){reasonSheet({title:'Why are you declining it?',intro:'The seller gets an email with this reason.',reasons:WHY,button:'Decline',noteLabel:'A short note for the seller (optional)'}).then(function(w){
  act(q(sb().from('adverts').update({status:'declined',review_note:(w.reason+(w.note?': '+w.note:'')).slice(0,500)}).eq('id',id).eq('status','pending').select('id')).then(function(r){if(!r.data||!r.data.length)throw new Error('not saved')}),'Declined. The seller has been emailed.','list/ads')},function(){})}},function(e){fail(g,e)})};
V.report=function(a){var id=a[0],g=loading('Reported advert',true);q(sb().from('advert_reports').select('id,advert_id,reason,details,created_at,status,adverts(id,kind,status,data)').eq('id',id).maybeSingle()).then(function(r){if(stale(g))return;var x=r.data;if(!x){app().innerHTML='<p class="empty">This report was not found.</p>';return}var ad=x.adverts||{};
 app().innerHTML='<h2>'+E(adName(ad))+'</h2><div class="card" style="border-color:#b3261e"><b>Reported: '+E(x.reason||'')+'</b>'+(x.details?'<p style="white-space:pre-wrap;overflow-wrap:anywhere;margin:6px 0 0">'+E(x.details)+'</p>':'')+'<small class="note">'+E(when(x.created_at))+'</small></div>'+adHtml(ad,null);
 if(x.status!=='open')return;
 bar('<button class="btn ghost" type="button" id="keep">Keep it up</button><button class="btn no" type="button" id="down">Take it down</button>');
 document.getElementById('down').onclick=function(){confirmSheet('Take this advert down?','It stops showing on the site straight away.','Take it down','no').then(function(){
  act(q(sb().from('adverts').update({status:'removed'}).eq('id',x.advert_id).select('id')).then(function(){return q(sb().from('advert_reports').update({status:'removed'}).eq('advert_id',x.advert_id).eq('status','open'))}),'Taken down.','list/ads')},function(){})};
 document.getElementById('keep').onclick=function(){act(q(sb().from('advert_reports').update({status:'dismissed'}).eq('id',id)),'Report closed. The advert stays up.','list/ads')}},function(e){fail(g,e)})};
})();
