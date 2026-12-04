/* TMC Admin: the smallest service worker that lets the admin app install. It stores nothing: no admin data is kept
   on the phone. Pages always come from the internet; with no signal, a plain "No connection" screen is shown. */
var OFFLINE='<!DOCTYPE html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#0B1C35"><title>No connection</title>'+
 '<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0B1C35;color:#fff;font:18px/1.5 system-ui,-apple-system,Segoe UI,Roboto,Arial,sans-serif;text-align:center;padding:24px;box-sizing:border-box}'+
 'h1{font-size:1.5rem;margin:0 0 8px}button{margin-top:20px;font:inherit;font-weight:700;padding:14px 28px;border-radius:12px;border:0;background:#38BDF8;color:#0B1C35}</style></head>'+
 '<body><div><h1>No connection</h1><p>Your phone is not connected to the internet. Nothing from the admin area is kept on this phone.</p><button onclick="location.reload()">Try again</button></div></body></html>';
self.addEventListener('install',function(){self.skipWaiting()});
self.addEventListener('activate',function(e){e.waitUntil(caches.keys().then(function(k){return Promise.all(k.map(function(n){return caches.delete(n)}))}).then(function(){return self.clients.claim()}))});
self.addEventListener('fetch',function(e){if(e.request.mode!=='navigate')return;
 e.respondWith(fetch(e.request,{cache:'no-store'}).catch(function(){return new Response(OFFLINE,{headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store'}})}))});
