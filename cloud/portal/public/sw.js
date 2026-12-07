/* Never cache authentication, API responses, documents, application JS, or financial records. */
const CACHE='alnoor-offline-2026.12.07-rc3';
const OFFLINE=['/offline.html','/app-icon-192.png'];
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(OFFLINE))));
self.addEventListener('activate',event=>event.waitUntil((async()=>{for(const name of await caches.keys())if(name.startsWith('alnoor-offline-')&&name!==CACHE)await caches.delete(name);})()));
self.addEventListener('message',event=>{if(event.data?.type==='ACTIVATE_APPROVED_UPDATE')event.waitUntil((async()=>{try{const response=await fetch('/release.json',{cache:'no-store'});if(!response.ok)return;const release=await response.json();if(release.approved===true&&release.state==='published'&&CACHE==='alnoor-offline-'+release.version)await self.skipWaiting();}catch{/* remain waiting */}})());});
self.addEventListener('fetch',event=>{const url=new URL(event.request.url);if(url.origin!==self.location.origin||event.request.method!=='GET')return;
 if(OFFLINE.includes(url.pathname)){event.respondWith(caches.open(CACHE).then(async cache=>(await cache.match(url.pathname))||fetch(event.request)));return;}
 if(event.request.mode==='navigate')event.respondWith(fetch(event.request,{cache:'no-store'}).catch(()=>caches.open(CACHE).then(cache=>cache.match('/offline.html'))));
});
