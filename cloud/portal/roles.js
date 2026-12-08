export const menus={
 general_manager:[['home','الرئيسية — الأخبار والإرشاد'],['employees','الموظفون وأصنافهم'],['daily','تحصيل الجباة اليوم'],['demoPayment','الدفع الإلكتروني'],['summary','الملخص المالي المركزي'],['billing','المطابقة المالية للشهر الحالي'],['debt','القوائم غير المدفوعة'],['aged','ديون الأشهر السابقة'],['outages','متابعة الذمم والقطوعات'],['all','قاعدة بيانات المشتركين'],['credit','الأرصدة الدائنة للمشتركين'],['tickets','شكاوى المواطنين']],
 it_admin:[['home','الرئيسية — الأخبار والإرشاد'],['employees','إدارة حسابات الدخول'],['createStaff','إنشاء حسابات الموظفين'],['scopes','تحديد المحلات'],['branches','إدارة الفروع'],['demoPayment','الدفع الإلكتروني'],['subscriberReset','تهيئة قاعدة المشتركين']],
 district_manager:[['home','الرئيسية — الأخبار والإرشاد'],['demoPayment','الدفع الإلكتروني'],['summary','الملخص المالي المركزي'],['director','مدير الدائرة'],['all','المشتركون والفواتير والذمم'],['aged','ديون الأشهر السابقة'],['outages','متابعة الذمم والقطوعات'],['tickets','طلبات المواطنين'],['credit','الأرصدة الدائنة للمشتركين']],
 auditor:[['home','الرئيسية — الأخبار والإرشاد'],['register','تسجيل المشتركين والعدادات'],['reading','اعتماد القراءة الشهرية'],['all','سجل المشتركين والقراءات'],['excel','قاعدة البيانات'],['importReview','أعداد المشتركين والبيانات المفقودة']],
 collector:[['home','الرئيسية — الأخبار والإرشاد'],['collection','البحث والتحصيل'],['history','سجلات العمليات']],
 media:[['home','الرئيسية — الأخبار والإرشاد'],['publish','نشر الأخبار والصور والفيديو'],['review','مراجعة وحذف المنشورات']],
 outages:[['home','الرئيسية — الأخبار والإرشاد'],['outages','مسؤول القطوعات — الإحالات اليومية']],
 custom:[['home','الرئيسية — الأخبار والإرشاد']]
};
for(const list of Object.values(menus))list.push(['settings','الإعدادات']);
export function makeMenu(nav,role,onChange){const list=menus[role]||[['home','الرئيسية — الأخبار والإرشاد']];nav.replaceChildren(...list.map(([id,title])=>{const b=document.createElement('button');b.type='button';b.id=id;b.textContent=title;b.dataset.section=id;b.onclick=()=>onChange(id);return b;}));nav.classList.remove('hidden');return list[0][0];}
export function labelFor(role,id){return menus[role]?.find(x=>x[0]===id)?.[1]||id;}
export function permitted(role,id){return (menus[role]||[['home']]).some(x=>x[0]===id);}
