import './design-system.css';
import {installUpdates} from './app-updates.js';
export function installAppShell(){
 const splash=document.querySelector('.app-splash');
 if(splash)requestAnimationFrame(()=>splash.remove());
 const viewport=window.visualViewport;
 if(viewport){const resize=()=>document.documentElement.style.setProperty('--visible-viewport',`${Math.round(viewport.height)}px`);viewport.addEventListener('resize',resize,{passive:true});resize();}
 installUpdates();
 if(import.meta.env.MODE==='preview')queueMicrotask(()=>import('./preview-fixtures.js').then(module=>module.installPreviewFixtures()));
}
