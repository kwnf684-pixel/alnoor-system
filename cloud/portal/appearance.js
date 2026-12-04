export const THEME_KEY='alnoor-appearance';
export function normalizeTheme(value){return value==='dark'?'dark':'light';}
export function installAppearance(button){
 if(!button)return;
 let saved;try{saved=localStorage.getItem(THEME_KEY);}catch{}
 function apply(value){const theme=normalizeTheme(value);document.documentElement.dataset.theme=theme;button.textContent=theme==='dark'?'☀ الوضع النهاري':'☾ الوضع الداكن';button.setAttribute('aria-pressed',String(theme==='dark'));try{localStorage.setItem(THEME_KEY,theme);}catch{}}
 apply(saved);button.addEventListener('click',()=>apply(document.documentElement.dataset.theme==='dark'?'light':'dark'));
}
