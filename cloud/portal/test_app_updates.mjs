import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {CURRENT_BUILD,isAvailableRelease,canApplyUpdate,appliedBuild,isCurrentAnnouncement} from './app-updates.js';
const current=JSON.parse(readFileSync(new URL('./public/release.json',import.meta.url),'utf8'));
assert.equal(current.build,CURRENT_BUILD);assert.equal(isAvailableRelease(current),false);
const published={...current,build:CURRENT_BUILD+1,state:'published',approved:true};
assert.equal(isCurrentAnnouncement({...published,build:CURRENT_BUILD,announcement:true}),true);assert.equal(isCurrentAnnouncement({...published,announcement:true}),false);assert.equal(isCurrentAnnouncement({...current,state:'candidate',approved:false,announcement:true}),false);
assert.equal(isAvailableRelease(published),true);assert.equal(isAvailableRelease({...published,approved:false}),false);assert.equal(isAvailableRelease({...published,state:'candidate'}),false);assert.equal(isAvailableRelease({...published,serverCompatibility:'unknown'}),false);assert.equal(isAvailableRelease({...published,build:CURRENT_BUILD}),false);
assert.equal(canApplyUpdate(),true);for(const key of ['authenticated','dirty','inProgress'])assert.equal(canApplyUpdate({[key]:true}),false);assert.equal(canApplyUpdate({authenticated:true,safeIdle:true}),true);assert.equal(canApplyUpdate({authenticated:true,safeIdle:true,dirty:true}),false);
assert.equal(appliedBuild(String(CURRENT_BUILD)),true);assert.equal(appliedBuild(String(CURRENT_BUILD+1)),false);assert.equal(appliedBuild(null),false);
const sw=readFileSync(new URL('./public/sw.js',import.meta.url),'utf8');assert.match(sw,/OFFLINE=\['\/offline.html','\/app-icon-192.png'\]/);assert.match(sw,/event.request.method!=='GET'/);assert.match(sw,/url.origin!==self.location.origin/);assert.match(sw,/release.approved===true&&release.state==='published'/);
for(const portal of ['staff','citizen']){const m=JSON.parse(readFileSync(new URL('./public/'+portal+'-manifest.webmanifest',import.meta.url),'utf8'));assert.equal(m.display,'standalone');assert.equal(m.dir,'rtl');assert.ok(m.icons.some(x=>x.purpose==='maskable'));}
console.log('PASS: candidate suppression, compatible approved builds only, defer on authenticated/dirty/pending work, restricted offline cache, both manifests.');
