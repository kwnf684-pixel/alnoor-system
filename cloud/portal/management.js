const titles={general_manager:'المدير المفوض',district_manager:'مدير الدائرة',it_admin:'تقنية المعلومات',auditor:'المدقق',collector:'الجابي',media:'الإعلام',outages:'القطوعات'};
function el(tag,value='',cls=''){const node=document.createElement(tag);node.textContent=value;if(cls)node.className=cls;return node;}
export function newsCard(news){
 const article=el('article','','news-card');article.append(el('h3',news.title),el('p',[news.category,news.publication_date].filter(Boolean).join(' — '),'note'),el('p',news.body,'news-body'));
 // Import supports the original local data URLs; do not interpret arbitrary HTML or SVG.
 const data=String(news.media||'');
 if(/^data:image\/(jpeg|png|gif|webp);base64,[A-Za-z0-9+/=\r\n]+$/i.test(data)){const image=el('img');image.src=data;image.alt='صورة المنشور';image.loading='lazy';article.append(image);}
 else if(/^data:video\/(mp4|webm);base64,[A-Za-z0-9+/=\r\n]+$/i.test(data)){const video=el('video');video.src=data;video.controls=true;video.preload='metadata';article.append(video);}
 return article;
}
export async function renderDirectory(client,panel,staff){
 const [registry,active]=await Promise.all([client.from('alnoor_staff_registry').select('staff_login,full_name,staff_role,original_active,scope_keys,role_title').order('staff_login'),client.from('staff_members').select('staff_login,active')]);
 if(registry.error||active.error)throw Error('تعذر قراءة سجل الموظفين');
 const accounts=new Map(active.data.map(x=>[x.staff_login,x.active]));
 const table=el('table'),head=el('thead'),headRow=el('tr');for(const h of ['رقم الموظف','اسم الموظف','الصنف','نطاق التكليف','الحالة المحلية','حالة الدخول السحابي','الإجراء'])headRow.append(el('th',h));head.append(headRow);table.append(head);const body=el('tbody');
 for(const x of registry.data){const row=el('tr');for(const value of [x.staff_login,x.full_name,x.role_title||titles[x.staff_role]||x.staff_role,x.scope_keys?.join('، ')||'—',x.original_active?'مفعّل':'متوقف',accounts.has(x.staff_login)?(accounts.get(x.staff_login)?'مفعّل':'متوقف'):'بانتظار التفعيل'])row.append(el('td',value));const action=el('td');
 if(!accounts.has(x.staff_login)&&x.original_active&&x.staff_role!=='general_manager'&&(staff.staff_role==='general_manager'||(staff.staff_role==='it_admin'&&x.staff_role!=='it_admin'))){const b=el('button','تفعيل الدخول');b.type='button';b.onclick=()=>activationForm(client,panel,x,staff);action.append(b);}else action.textContent='—';row.append(action);body.append(row);}
 table.append(body);const wrap=el('div','','tablewrap');wrap.append(table);panel.append(wrap,el('p','اختر تفعيل الدخول للحساب المطلوب وحدّد كلمة مرور سحابية؛ سيتم حفظ رقم الموظف والصنف ونطاق تكليفه كما هي في النظام المحلي.','note'));
}
function activationForm(client,panel,employee,staff){
 panel.querySelector('#activationForm')?.remove();const form=el('form','','activation-form');form.id='activationForm';const title=el('h3','تفعيل حساب '+employee.full_name+' — '+employee.staff_login);const label=el('label','كلمة المرور الجديدة (12 حرفاً على الأقل)');const pass=el('input');pass.type='password';pass.autocomplete='new-password';pass.minLength=12;pass.maxLength=128;pass.required=true;label.append(pass);const confirmLabel=el('label','تأكيد كلمة المرور');const confirmation=el('input');confirmation.type='password';confirmation.autocomplete='new-password';confirmation.required=true;confirmLabel.append(confirmation);const save=el('button','حفظ وتفعيل الدخول');const cancel=el('button','إلغاء','secondary');cancel.type='button';const status=el('p','','note');cancel.onclick=()=>{pass.value=confirmation.value='';form.remove();};form.append(title,label,confirmLabel,save,cancel,status);panel.prepend(form);pass.focus();
 form.onsubmit=async event=>{event.preventDefault();if(pass.value!==confirmation.value){status.textContent='كلمتا المرور غير متطابقتين.';return;}const password=pass.value;save.disabled=cancel.disabled=true;status.textContent='جاري التفعيل...';try{const r=await client.functions.invoke('alnoor-identity',{body:{action:'staff_activate_legacy',staff_login:employee.staff_login,password}});if(r.error||!r.data?.ok)throw Error('تعذر التفعيل. تحقق من عدم وجود الحساب مسبقاً ومن قوة كلمة المرور.');pass.value=confirmation.value='';if(!form.isConnected)return;panel.replaceChildren(el('h2','الموظفون وأصنافهم'),el('p','تم تفعيل حساب الموظف بنجاح. سيطلب منه إعداد المصادقة الثنائية عند الدخول.','note'));await renderDirectory(client,panel,staff);}catch(e){status.textContent=e.message;}finally{pass.value=confirmation.value='';save.disabled=cancel.disabled=false;}};
}
