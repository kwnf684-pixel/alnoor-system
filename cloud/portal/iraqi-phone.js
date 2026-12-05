export function normalizeIraqiPhone(value){
 const raw=String(value??'').trim().replace(/[٠-٩]/g,c=>'٠١٢٣٤٥٦٧٨٩'.indexOf(c)).replace(/[۰-۹]/g,c=>'۰۱۲۳۴۵۶۷۸۹'.indexOf(c)).replace(/[\s()-]/g,'');
 const local=raw.match(/^0(7\d{9})$/),international=raw.match(/^(?:\+964|00964|964)(7\d{9})$/);
 return local?'+964'+local[1]:international?'+964'+international[1]:null;
}
export function citizenPhoneLogin(value){const phone=normalizeIraqiPhone(value);return phone?'citizen-'+phone.slice(1)+'@alnoor.example':null;}
export function citizenSelfLogin(value){const phone=normalizeIraqiPhone(value);return phone?'guest-'+phone.slice(1)+'@alnoor.example':null;}
