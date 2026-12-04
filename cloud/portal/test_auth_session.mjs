import assert from 'node:assert/strict';
import {tabStorage} from './auth-session.js';
const items=new Map();globalThis.sessionStorage={getItem:k=>items.get(k)??null,setItem:(k,v)=>items.set(k,v),removeItem:k=>items.delete(k)};
const first=tabStorage();first.setItem('staff','synthetic-session');first.setItem('section','excel');const reloaded=tabStorage();assert.equal(reloaded.getItem('staff'),'synthetic-session');assert.equal(reloaded.getItem('section'),'excel');assert.equal(reloaded.getItem('citizen'),null);reloaded.removeItem('staff');assert.equal(tabStorage().getItem('staff'),null);console.log('PASS: tab session survives reload, independent keys and explicit logout removal.');
