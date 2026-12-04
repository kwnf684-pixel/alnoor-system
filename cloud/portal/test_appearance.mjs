import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {installAppearance,normalizeTheme,THEME_KEY} from './appearance.js';
const memory=new Map([[THEME_KEY,'dark']]);globalThis.localStorage={getItem:k=>memory.get(k),setItem:(k,v)=>memory.set(k,v)};
globalThis.document={documentElement:{dataset:{}}};const button={setAttribute(k,v){this[k]=v;},addEventListener(k,fn){this[k]=fn;}};
installAppearance(button);assert.equal(document.documentElement.dataset.theme,'dark');assert.equal(button['aria-pressed'],'true');button.click();assert.equal(memory.get(THEME_KEY),'light');assert.equal(document.documentElement.dataset.theme,'light');button.click();assert.equal(memory.get(THEME_KEY),'dark');assert.equal(normalizeTheme('invalid'),'light');
const staff=readFileSync(new URL('./index.html',import.meta.url),'utf8'),citizen=readFileSync(new URL('./citizen.html',import.meta.url),'utf8');
assert.equal((staff.match(/id="roleNav"/g)||[]).length,1);assert.ok(staff.indexOf('id="staffSidebar"')<staff.indexOf('id="roleNav"'));assert.ok(staff.includes('id="staffSectionTitle"'));assert.ok(staff.includes('id="sidebarToggle"'));for(const html of [staff,citizen])assert.ok(html.includes('id="themeToggle"'));
console.log('PASS: saved appearance, toggle, and shared portal controls.');
