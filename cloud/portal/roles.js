export const menus={
 general_manager:[['home','الرئيسية — الأخبار والإرشاد'],['employees','الموظفون وأصنافهم'],['daily','تحصيل الجباة اليوم'],['summary','الملخص المالي المركزي'],['debt','القوائم غير المدفوعة'],['aged','ديون الأشهر السابقة'],['outages','متابعة الذمم والقطوعات'],['all','قاعدة بيانات المشتركين'],['tickets','طلبات المواطنين'],['passwords','تغيير كلمات المرور'],['credit','الأرصدة الدائنة للمشتركين']],
 it_admin:[['home','الرئيسية — الأخبار والإرشاد'],['employees','إدارة حسابات الدخول'],['scopes','تحديد المحلات'],['branches','إدارة الفروع']],
 district_manager:[['home','الرئيسية — الأخبار والإرشاد'],['summary','الملخص المالي المركزي'],['director','مدير الدائرة'],['all','المشتركون والفواتير والذمم'],['aged','ديون الأشهر السابقة'],['outages','متابعة الذمم والقطوعات'],['tickets','طلبات المواطنين'],['credit','الأرصدة الدائنة للمشتركين']],
 auditor:[['home','الرئيسية — الأخبار والإرشاد'],['register','تسجيل المشتركين والعدادات'],['reading','اعتماد القراءة الشهرية'],['all','سجل المشتركين والقراءات'],['excel','تحديث قاعدة البيانات من Excel']],
 collector:[['collection','البحث والتحصيل'],['history','سجلات العمليات']],
 media:[['home','الرئيسية — الأخبار والإرشاد'],['publish','نشر الأخبار والصور والفيديو'],['review','مراجعة وحذف المنشورات']],
 outages:[['outages','مسؤول القطوعات — الإحالات اليومية']]
};
export function makeMenu(nav,role,onChange){const list=menus[role]||[['home','الرئيسية — الأخبار والإرشاد']];nav.replaceChildren(...list.map(([id,title])=>{const b=document.createElement('button');b.type='button';b.id=id;b.textContent=title;b.onclick=()=>onChange(id);return b;}));nav.classList.toggle('hidden',role==='outages');return list[0][0];}
export function labelFor(role,id){return menus[role]?.find(x=>x[0]===id)?.[1]||id;}
export function permitted(role,id){return (menus[role]||[['home']]).some(x=>x[0]===id);}
