// simple line illustrations for the hand car wash price list (vehicle sizes and wash types). Plain SVG, no outside files.
const C='#0B1C35',B='#38BDF8',Y='#FFD43B';
const wheel=(x,y,r)=>`<circle cx="${x}" cy="${y}" r="${r}" fill="${C}"/><circle cx="${x}" cy="${y}" r="${r*.45}" fill="#fff"/>`;
const V={
 small:`<g transform="translate(9 6) scale(.78)"><path d="M6 24 V19 Q6 16 9 15.5 L15 14.5 L21 9 Q22.5 8 25 8 H38 Q41 8 42.5 10 L46 15 Q52 15.5 54 17.5 Q55 19 55 21 V24 Z" fill="${C}"/><path d="M23 10.3 H31 V14.3 H18.5 Z M33 10.3 H38 Q40 10.3 41 12 L42.3 14.3 H33 Z" fill="${B}"/>${wheel(16,24,5)}${wheel(45,24,5)}</g>`,
 medium:`<path d="M3 24 V19.5 Q3 17 6 16.5 L14 15 L21 9.5 Q23 8 26 8 H39 Q42 8 44 10 L49.5 15 Q57 15.8 59.5 17.5 Q61 18.8 61 21 V24 Z" fill="${C}"/><path d="M24 10.3 H32 V14.5 H18.5 Z M34 10.3 H39 Q41.5 10.3 43 12 L45.5 14.5 H34 Z" fill="${B}"/>${wheel(15,24,5)}${wheel(49,24,5)}`,
 large:`<path d="M3 25 V15 Q3 12.5 6 12 L13 11 L17 4.5 Q18 3 20.5 3 H47 Q50 3 51.5 5 L56 11.5 Q61 12.5 61 16 V25 Z" fill="${C}"/><path d="M20 5.5 H32 V11 H16.5 Z M34 5.5 H47 Q49 5.5 50 7 L53 11 H34 Z" fill="${B}"/><rect x="21" y="1" width="24" height="1.6" rx=".8" fill="${C}"/>${wheel(15,25,5.6)}${wheel(49,25,5.6)}`,
 van:`<path d="M2 25 V5 Q2 3 4 3 H44 Q46.5 3 48 5 L55 13 Q61 14 62 17 V25 Z" fill="${C}"/><path d="M45 5.5 L51.5 13 H45 Z" fill="${B}"/><rect x="6" y="6.5" width="34" height="1.4" rx=".7" fill="${B}" opacity=".5"/>${wheel(14,25,5.4)}${wheel(50,25,5.4)}`};
const drop=(x,y,s)=>`<path d="M${x} ${y} q${-3*s} ${4.2*s} ${-3*s} ${6*s} a${3*s} ${3*s} 0 0 0 ${6*s} 0 q0 ${-1.8*s} ${-3*s} ${-6*s}Z" fill="${B}"/>`;
const star=(x,y,s,f)=>`<path d="M${x} ${y-5*s} L${x+1.3*s} ${y-1.3*s} L${x+5*s} ${y} L${x+1.3*s} ${y+1.3*s} L${x} ${y+5*s} L${x-1.3*s} ${y+1.3*s} L${x-5*s} ${y} L${x-1.3*s} ${y-1.3*s}Z" fill="${f||Y}"/>`;
const car=(t)=>`<g transform="${t}">${V.medium}</g>`;
const W={
 outside:`${car('translate(0 18)')}${drop(14,1,1)}${drop(26,5,0.8)}${drop(38,0,1)}${drop(50,6,0.8)}`,
 inside:`${car('translate(0 18)')}${drop(10,2,0.85)}${drop(21,6,0.7)}<g transform="translate(48 7)" fill="none" stroke="${C}" stroke-width="2.2"><circle r="6.5" fill="${Y}"/><circle r="2"/><path d="M-6.5 0 H-2 M2 0 H6.5 M0 2 V6.5"/></g>`,
 valet:`${car('translate(0 18)')}${star(12,7,1.2)}${star(30,4,0.8,B)}${star(46,8,1.4)}${star(56,2,0.6,B)}`};
const svg=(inner,vb,w,h)=>`<svg viewBox="${vb}" width="${w}" height="${h}" aria-hidden="true" style="display:block">${inner}</svg>`;
module.exports={veh:k=>svg(V[k],'0 0 64 32',64,32),wash:k=>svg(W[k],'0 -2 64 50',64,50),V,W};
