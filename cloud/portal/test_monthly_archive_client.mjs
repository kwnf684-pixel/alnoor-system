import assert from 'node:assert/strict';
import {archiveRpc,failure} from './monthly-archive-client.js';
const args={p_sha:'a'.repeat(64),p_rows:[{row:2}]};let calls=[];
const client={rpc:async(name,a)=>{calls.push([name,a]);return calls.length<3?{status:503,error:{code:'PGRST003'}}:{status:200,error:null,data:{accepted:1}};}};
assert.equal((await archiveRpc(client,'append',args,async()=>{})).data.accepted,1);assert.equal(calls.length,3);assert.ok(calls.every(([,a])=>a===args));
calls=[];const noPermission={rpc:async()=>{calls.push(1);return {status:403,error:{code:'42501'}};}};assert.match(failure(await archiveRpc(noPermission,'append',args,async()=>{}),'الحفظ'),/صلاحية/);assert.equal(calls.length,1);
assert.match(failure({error:{code:'PGRST202'}},'الحفظ'),/غير مفعلة/);
console.log('PASS: bounded transient retries preserve same file and rows; permissions and missing backend fail closed.');
