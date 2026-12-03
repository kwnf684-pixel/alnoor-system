import assert from 'node:assert/strict';
import {prepareAuthenticator,qrImageSource,normalizeCode} from './mfa.js';
const removed=[];let enrolls=0;
const api={listFactors:async()=>({data:{all:[{id:'old',factor_type:'totp',status:'unverified'},{id:'phone',factor_type:'phone',status:'unverified'}]}}),unenroll:async({factorId})=>{removed.push(factorId);return {data:{}}},enroll:async()=>{enrolls++;return {data:{id:'fresh',totp:{qr_code:'data:image/svg+xml;utf-8,<svg fill="#fff"/>',secret:'TEST-KEY'}}}}};
const first=await prepareAuthenticator(api);assert.equal(first.id,'fresh');assert.deepEqual(removed,['old']);assert.equal(enrolls,1);assert.match(qrImageSource(first.qr),/%23fff/);
api.listFactors=async()=>({data:{all:[{id:'verified',factor_type:'totp',status:'verified'},{id:'abandoned',factor_type:'totp',status:'unverified'}]}});assert.deepEqual(await prepareAuthenticator(api),{verified:true,id:'verified'});assert.equal(enrolls,1);assert.deepEqual(removed,['old']);assert.equal(normalizeCode('١٢٣ ٤٥٦'),'123456');
console.log('PASS: unfinished TOTP retry, verified-factor preservation, QR encoding, Arabic code normalization');
