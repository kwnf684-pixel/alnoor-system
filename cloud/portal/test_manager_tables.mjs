import assert from 'node:assert/strict';
import {requestPage,displayPage} from './manager-tools.js';
for(const size of [100,300]){const records=Array.from({length:341},(_,i)=>i+1);for(let p=1;p<=7;p++){const server=requestPage(p,size,true),data={page:server,pages:Math.ceil(records.length/size),count:records.length,rows:records.slice((server-1)*size,server*size)},v=displayPage(data,p,size,true);assert.equal(v.page,p);assert.equal(v.pages,7);assert.deepEqual(v.rows,records.slice((p-1)*50,p*50));assert.equal(v.offset,(p-1)*50);}const empty=displayPage({page:1,pages:1,count:0,rows:[]},1,size,true);assert.equal(empty.pages,1);assert.equal(empty.rows.length,0);}
assert.equal(requestPage(3,100,false),3);assert.deepEqual(displayPage({page:2,pages:3,rows:[1,2],count:202},2,100,false).rows,[1,2]);
console.log('PASS: manager-only 50-record pagination, final page and existing director pagination.');
