// Keep the authenticated session in the current browser tab across reloads.
// Do not persist a password, MFA secret, or subscriber data.
export function tabStorage(){const fallback=new Map();function store(){try{return globalThis.sessionStorage;}catch{return null;}}return {getItem(key){try{return store()?.getItem(key)??fallback.get(key)??null;}catch{return fallback.get(key)??null;}},setItem(key,value){try{store()?.setItem(key,value);}catch{}fallback.set(key,value);},removeItem(key){try{store()?.removeItem(key);}catch{}fallback.delete(key);}};}
