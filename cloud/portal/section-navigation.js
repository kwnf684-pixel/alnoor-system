// Route state contains only public section names, never subscriber data or inputs.
export function createSectionNavigator(namespace,allowed,render,env=window){
 let current=null,revision=0;const scrolls=new Map();
 const read=()=>new URL(env.location.href).searchParams.get('section');
 async function go(section,{fromHistory=false}={}){
  if(!allowed(section))return false;
  const previous=current;if(previous)scrolls.set(previous,env.scrollY||0);const token=++revision;current=section;
  if(!fromHistory){const url=new URL(env.location.href);url.searchParams.set('section',section);const state={alnoorPortal:namespace,section};if(previous&&previous!==section)env.history.pushState(state,'',url);else env.history.replaceState(state,'',url);}
  await render(section);if(token!==revision)return false;env.requestAnimationFrame(()=>{if(token===revision)env.scrollTo({top:scrolls.get(section)||0,behavior:'auto'});});return true;
 }
 env.addEventListener('popstate',()=>{const section=read();if(section&&allowed(section))void go(section,{fromHistory:true});else if(current){const url=new URL(env.location.href);url.searchParams.set('section',current);env.history.replaceState({alnoorPortal:namespace,section:current},'',url);}});
 return {go,preferred(value){const route=read();return route&&allowed(route)?route:value;},reset(){current=null;revision++;scrolls.clear();const url=new URL(env.location.href);url.searchParams.delete('section');env.history.replaceState(null,'',url);}};
}
