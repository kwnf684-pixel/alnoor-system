// Play only the most visible video, without blocking navigation or loading other clips.
export function mostVisible(entries){
 let best=null;
 for(const entry of entries)if(entry.slot.isConnected&&entry.ratio>=0.5&&(!best||entry.ratio>best.ratio))best=entry;
 return best;
}
const entries=new Map();let active=null,observer=null,cleanup=null,soundPreferred=true;
export function setReelSound(video,enabled){soundPreferred=enabled;video.muted=!enabled;if(enabled&&video.paused)void video.play().catch(()=>{});}
function pause(entry){entry?.video?.pause();}
function refresh(){
 for(const [slot,entry] of entries)if(!slot.isConnected){pause(entry);observer?.unobserve(slot);entries.delete(slot);}
 const next=document.hidden?null:mostVisible(entries.values());
 if(next===active){if(!next)for(const entry of entries.values())pause(entry);return;}
 pause(active);active=next;
 if(next)void activate(next);
 if(!entries.size){observer?.disconnect();cleanup?.disconnect();observer=cleanup=null;document.removeEventListener('visibilitychange',refresh);}
}
async function activate(entry){
 const video=entry.video||await entry.load();
 if(!video||active!==entry||document.hidden||!entry.slot.isConnected)return;
 entry.video=video;
 // Prefer audible playback; mobile browsers may require a gesture before audio.
 video.muted=!soundPreferred;
 try{await video.play();}catch{if(active!==entry||document.hidden||!entry.slot.isConnected)return;video.muted=true;try{await video.play();}catch{/* Manual controls remain available. */}}
 if(active!==entry||document.hidden||!entry.slot.isConnected)video.pause();
}
export function watchReel(slot,load){
 if(typeof IntersectionObserver!=='function')return;
 if(!observer){
  observer=new IntersectionObserver(changes=>{for(const change of changes){const entry=entries.get(change.target);if(entry)entry.ratio=change.isIntersecting?change.intersectionRatio:0;}refresh();},{threshold:[0,.25,.5,.65,.8,.9,1]});
  cleanup=new MutationObserver(()=>{if([...entries.keys()].some(slot=>!slot.isConnected))refresh();});
  cleanup.observe(document.body,{childList:true,subtree:true});
  document.addEventListener('visibilitychange',refresh);
 }
 const entry={slot,load,ratio:0,video:null};entries.set(slot,entry);observer.observe(slot);
 return video=>{entry.video=video;video.addEventListener('play',()=>{for(const other of entries.values())if(other!==entry)pause(other);if(document.hidden||!slot.isConnected)video.pause();});};
}
