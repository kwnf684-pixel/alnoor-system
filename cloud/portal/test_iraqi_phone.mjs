import assert from 'node:assert/strict';
import {normalizeIraqiPhone as n,citizenPhoneLogin,citizenSelfLogin} from './iraqi-phone.js';
for(const input of ['07701234567','+9647701234567','009647701234567','9647701234567','٠٧٧٠١٢٣٤٥٦٧','۰۷۷۰۱۲۳۴۵۶۷','0770 123 4567']) assert.equal(n(input),'+9647701234567');
for(const input of ['','test@example.com','+12025550123','+964177012345','0770123456','077012345678','+96407701234567'])assert.equal(n(input),null);
assert.equal(citizenPhoneLogin('٠٧٧٠١٢٣٤٥٦٧'),'citizen-9647701234567@alnoor.example');assert.equal(citizenPhoneLogin('staff1000@alnoor.example'),null);
assert.equal(citizenSelfLogin('٠٧٧٠١٢٣٤٥٦٧'),'guest-9647701234567@alnoor.example');assert.notEqual(citizenSelfLogin('07701234567'),citizenPhoneLogin('07701234567'));assert.equal(citizenSelfLogin('staff1000@alnoor.example'),null);
console.log('PASS: Iraqi mobile normalization, Arabic digits, and non-Iraqi rejection.');
