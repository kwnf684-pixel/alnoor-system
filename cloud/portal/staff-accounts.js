import {node} from './content.js';
import {menus} from './roles.js';
const areas={'زيونة':['710','712','714','716','718'],'الغدير':['704','706'],'شارع فلسطين':['105','506','508','510','720','722','724']};
const roles={district_manager:'مدير الدائرة',auditor:'مدقق',collector:'جابي',media:'إعلامي',outages:'مسؤول القطوعات',custom:'الأخبار والإعدادات فقط'};
function field(grid,title,type='text',value=''){const l=node('label',title),i=node('input');i.type=type;i.value=value;i.required=true;l.append(i);grid.append(l);return i;}
function selectRole(grid,list,current=''){const l=node('label','صنف الحساب والصلاحيات'),s=node('select');s.required=true;s.append(new Option('اختر الصنف',''),...Object.entries(roles).map(([k,v])=>new Option(v,k)),...list.map(p=>new Option(p.name,p.id)));s.value=current;l.append(s);grid.append(l);return s;}
function sections(role){return (menus[role]||[['home','الرئيسية'],['settings','الإعدادات']]).map(x=>x[1]).join('، ');}
async function profiles(client){const r=await client.from('alnoor_staff_role_profiles').select('id,name,base_role').order('name');if(r.error)throw Error('تعذر قراءة الأصناف');return r.data;}
function passwords(grid){const p=field(grid,'كلمة المرور الجديدة','password'),c=field(grid,'تأكيد كلمة المرور','password');for(const x of [p,c]){x.minLength=12;x.maxLength=128;x.autocomplete='new-password';}return {p,c,valid:()=>p.value===c.value&&p.value.length>=12&&!/^\d+$/.test(p.value),clear:()=>{p.value=c.value='';}};}
function accountForm(client,panel,list,e,after){const form=node('form','','activation-form'),grid=node('div','','grid role-grid'),status=node('p','','note'),number=field(grid,'الرقم الوظيفي','text',e?.employee_number||e?.staff_login||''),username=field(grid,'اسم المستخدم','text',e?.username||e?.staff_login||''),name=field(grid,'الاسم الكامل','text',e?.full_name||''),role=selectRole(grid,list,e?.role_profile_id||e?.staff_role||''),pass=e?null:passwords(grid);number.pattern='[0-9]{4,12}';number.inputMode='numeric';name.minLength=3;name.maxLength=160;username.minLength=3;username.maxLength=40;const scope=node('fieldset','','scope-fieldset'),rights=node('p','','note'),save=node('button',e?'حفظ التعديلات':'إنشاء وتفعيل الحساب');scope.append(node('legend','المحلات المخولة'));for(const [area,ms] of Object.entries(areas)){const group=node('fieldset','','scope-fieldset'),checks=node('div','','grid role-grid');group.append(node('legend',area),checks);for(const m of ms){const l=node('label',m,'scope-option'),x=node('input');x.type='checkbox';x.value=area+':'+m;x.checked=e?.scope_keys?.includes(x.value)||false;l.prepend(x);checks.append(l);}scope.append(group);}form.append(grid,scope,rights,save,status);if(e){const cancel=node('button','إلغاء','secondary');cancel.type='button';cancel.onclick=()=>panel.remove();form.append(cancel);}const chosen=()=>{const p=list.find(x=>x.id===role.value);return {staff_role:p?.base_role||role.value,role_profile_id:p?.id||null};};const sync=()=>{const r=chosen().staff_role;scope.classList.toggle('hidden',!['auditor','district_manager'].includes(r));rights.textContent=r?'الأقسام المسموحة: '+sections(r):'';};role.onchange=sync;sync();form.onsubmit=async ev=>{ev.preventDefault();const selected=chosen(),scoped=['auditor','district_manager'].includes(selected.staff_role),keys=scoped?[...scope.querySelectorAll('input:checked')].map(x=>x.value):[];if(scoped&&!keys.length){status.textContent='حدد المحلات المخولة.';return;}if(!/^[a-zA-Z0-9_.-]{3,40}$/.test(username.value)||pass&&!pass.valid()){status.textContent='تحقق من اسم المستخدم وكلمة المرور.';return;}if(!confirm('تأكيد حفظ الحساب؟'))return;save.disabled=true;try{const r=await client.functions.invoke(e?'alnoor-staff-admin':'alnoor-identity',{body:{action:e?'update_staff':'staff_create',staff_login:e?.staff_login||number.value,employee_number:number.value,username:username.value.toLowerCase(),full_name:name.value.trim(),...selected,scope_keys:keys,...(pass?{password:pass.p.value}:{})}});if(r.error||!r.data?.ok)throw Error('تعذر الحفظ؛ تحقق من عدم تكرار الرقم أو الاسم ومن الصلاحيات.');status.textContent='تم الحفظ بنجاح.';if(e)await after();else{form.reset();sync();}}catch(err){status.textContent=err.message;}finally{pass?.clear();save.disabled=false;}};panel.append(form);return form;}
export async function staffCreationPanel(client,panel){
 const list=await profiles(client),box=node('div'),form=node('form','','activation-form'),grid=node('div','','grid role-grid');
 const name=field(grid,'اسم الصنف الجديد'),permissionLabel=node('label','مجموعة صلاحيات جاهزة (اختياري)'),base=node('select');
 const rights=node('p','','note'),status=node('p','','note'),save=node('button','إنشاء الصنف');
 name.minLength=2;
 name.maxLength=100;
 base.append(new Option('دون صلاحيات إضافية',''),...Object.entries(roles).filter(([role])=>role!=='custom').map(([role,title])=>new Option(title,role)));
 permissionLabel.append(base);
 grid.append(permissionLabel);
 function showRights(){
  rights.textContent='الأقسام المسموحة لهذا الصنف: '+sections(base.value||'custom');
 }
 base.onchange=showRights;
 showRights();
 form.append(grid,rights,save,status);
 panel.append(node('h3','إنشاء حساب موظف'),box,node('h3','إضافة صنف وظيفي جديد'),form);
 const account=accountForm(client,box,list);
 form.onsubmit=async e=>{
  e.preventDefault();
  if(save.disabled)return;
  const profileName=name.value.trim();
  if(profileName.length<2){status.textContent='أدخل اسماً للصنف من حرفين على الأقل.';return;}
  save.disabled=true;
  try{
   const r=await client.functions.invoke('alnoor-staff-admin',{body:{action:'create_role_profile',name:profileName,base_role:base.value||'custom'}});
   if(r.error||!r.data?.ok)throw Error('تعذر إنشاء الصنف؛ تحقق من الصلاحية ومن عدم تكرار الاسم.');
   const profile=r.data.profile;
   list.push(profile);
   account.querySelector('select').append(new Option(profile.name,profile.id));
   form.reset();
   showRights();
   status.textContent='تم إنشاء الصنف وهو متاح لاختيار الموظفين.';
  }catch(err){status.textContent=err.message;}finally{save.disabled=false;}
 };
}
export async function staffEditor(client,panel,e,hasAccount,after){panel.querySelector('#staffEditBox')?.remove();const box=node('div');box.id='staffEditBox';box.append(node('h3','تعديل بيانات '+e.full_name));panel.prepend(box);try{accountForm(client,box,await profiles(client),e,after);if(hasAccount){const form=node('form','','activation-form'),grid=node('div','','grid role-grid'),pass=passwords(grid),status=node('p','','note'),save=node('button','إعادة تعيين كلمة المرور');form.append(node('h3','إعادة تعيين كلمة المرور'),grid,save,status);box.append(form);form.onsubmit=async ev=>{ev.preventDefault();if(!pass.valid()){status.textContent='اختر كلمة مرور قوية ومطابقة.';return;}if(!confirm('تأكيد تغيير كلمة المرور؟'))return;save.disabled=true;try{const r=await client.functions.invoke('alnoor-staff-admin',{body:{action:'reset_password',staff_login:e.staff_login,password:pass.p.value}});if(r.error||!r.data?.ok)throw Error('تعذر تغيير كلمة المرور.');status.textContent='تم تغيير كلمة المرور.';}catch(err){status.textContent=err.message;}finally{pass.clear();save.disabled=false;}};}box.scrollIntoView({block:'start'});}catch(err){box.append(node('p',err.message,'note'));}}
