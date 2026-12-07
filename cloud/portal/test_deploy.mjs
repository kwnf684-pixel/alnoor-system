import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
const server=spawn(process.execPath,['serve.mjs'],{cwd:new URL('.',import.meta.url),env:{...process.env,PORT:'4182',ALNOOR_BIND_HOST:'127.0.0.1'},stdio:['ignore','pipe','pipe'],windowsHide:true});
try{
 await Promise.race([once(server.stdout,'data'),once(server,'exit').then(([code])=>{throw Error(`Server exited: ${code}`);}),new Promise((_,reject)=>setTimeout(()=>reject(Error('Server startup timeout')),10000))]);
 const origin='http://127.0.0.1:4182';const root=await fetch(origin);assert.equal(root.status,200);assert.match(root.headers.get('content-security-policy'),/frame-ancestors 'none'/);assert.equal(root.headers.get('cache-control'),'no-store');const html=await root.text();assert.match(html,/شركة النور الثاقب/);assert.equal((await fetch(origin+'/health')).status,200);assert.equal((await fetch(origin+'/staff.html')).status,200);
 const bundle=html.match(/src="(\/assets\/[^\"]+\.js)"/);assert.ok(bundle);assert.equal((await fetch(origin+bundle[1])).status,200);
 for(const path of ['/staff-manifest.webmanifest','/citizen-manifest.webmanifest','/app-icon-512.png','/app-icon-maskable.png','/offline.html','/sw.js','/release.json']){const r=await fetch(origin+path);assert.equal(r.status,200);assert.match(r.headers.get('cache-control'),/no-cache/);}
 const release=await(await fetch(origin+'/release.json')).json();assert.equal(release.approved,release.state==='published');if(release.approved)assert.equal(release.announcement,true);
 for(const path of ['/server.py','/cloud/portal/config.js','/alnoor_v38.sqlite3','/staff-local.html','/api/state'])assert.equal((await fetch(origin+path)).status,404);
 assert.equal((await fetch(origin+'/health',{method:'POST'})).status,405);
 console.log('PASS: portal and assets only, health check, HTTPS security headers, no local source or raw database endpoints.');
}finally{server.kill();}
