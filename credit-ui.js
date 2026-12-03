/* Read-only creditor balances, using the same invoice and payment amounts as the ledger. */
const creditUI={owner:'',area:'',mahala:'',query:'',page:1};
const creditPageSize=100;
function creditAmount(sub){const n=paid(sub)-billed(sub);return Number.isFinite(n)?Math.max(0,Math.round(n*100)/100):0}
function creditScopeItems(){
 const u=db.loginUsers?.[loggedIn?.number];if(!u||u.enabled===false)return [];
 if(u.role==='manager')return db.subscribers||[];
 if(u.role==='director'){const scope=db.assignments?.[u.scope];return scope?(db.subscribers||[]).filter(s=>hasScope(scope,s.area,String(s.mahala))):[]}
 return [];
}
function creditBalancePanel(){
 const owner=String(loggedIn?.number||'');if(owner!==creditUI.owner)Object.assign(creditUI,{owner,area:'',mahala:'',query:'',page:1});
 return `<section class="panel" id="creditBalancePanel"><h2>الأرصدة الدائنة للمشتركين</h2><p class="note">الرصيد الدائن هو المبلغ المستحق لصالح المشترك بعد خصم إجمالي الفواتير من التسديدات. تُعرض الأرصدة الدائنة كمبالغ موجبة، ولا تُحتسب ذمماً على المشترك.</p><div class="grid" id="creditMetrics"></div><div class="grid"><div><label for="creditArea">المنطقة</label><select id="creditArea"></select></div><div><label for="creditMahala">المحلة</label><select id="creditMahala"></select></div><div><label for="creditSearch">البحث بالاسم أو رقم الحساب أو المقياس</label><input id="creditSearch" type="search" value="${esc(creditUI.query)}" autocomplete="off"></div></div><p><button type="button" id="creditSearchBtn">بحث وتحديث</button> <button type="button" class="secondary" id="creditClear">إلغاء التصفية</button></p><div id="creditInfo" class="note" role="status"></div><div id="creditRows"></div><div class="daily-nav"><button id="creditPrevious" type="button">السابق</button><span id="creditPage" class="note"></span><button id="creditNext" type="button">التالي</button></div></section>`;
}
function creditVisible(){const panel=$('creditBalancePanel');return !!(panel&&panel.getClientRects().length&&['manager','director'].includes(loggedIn?.role))}
function creditOptions(id,values,selected,label){const el=$(id);el.innerHTML=`<option value="">${label}</option>`+values.map(v=>`<option value="${esc(v)}">${esc(v)}</option>`).join('');el.value=values.includes(selected)?selected:'';return el.value}
function creditActivate(){
 if(!creditVisible())return;
 const items=creditScopeItems(),unique=list=>[...new Set(list.map(x=>String(x??'')).filter(Boolean))].sort((a,b)=>a.localeCompare(b,'ar',{numeric:true}));
 creditUI.area=creditOptions('creditArea',unique(items.map(s=>s.area)),creditUI.area,'جميع المناطق');
 creditUI.mahala=creditOptions('creditMahala',unique(items.filter(s=>!creditUI.area||String(s.area)===creditUI.area).map(s=>s.mahala)),creditUI.mahala,'جميع المحلات');
 const credited=items.map(s=>({s,amount:creditAmount(s)})).filter(x=>x.amount>0);
 const sum=rows=>Math.round(rows.reduce((n,x)=>n+x.amount,0)*100)/100;
 const query=creditUI.query.trim().toLocaleLowerCase();
 const shown=credited.filter(({s})=>(!creditUI.area||String(s.area)===creditUI.area)&&(!creditUI.mahala||String(s.mahala)===creditUI.mahala)&&(!query||[s.name,s.account,s.meter,s.subscription].some(v=>String(v??'').toLocaleLowerCase().includes(query)))).sort((a,b)=>b.amount-a.amount||String(a.s.account).localeCompare(String(b.s.account)));
 $('creditMetrics').innerHTML=`<div class="metric">الحسابات ذات الرصيد الدائن ضمن الصلاحية<b>${fmt(credited.length)}</b></div><div class="metric">إجمالي الأرصدة الدائنة ضمن الصلاحية<b>${fmt(sum(credited))} د.ع</b></div><div class="metric">عدد نتائج البحث<b>${fmt(shown.length)}</b></div><div class="metric">إجمالي نتائج البحث<b>${fmt(sum(shown))} د.ع</b></div>`;
 const pages=Math.max(1,Math.ceil(shown.length/creditPageSize));creditUI.page=Math.min(pages,Math.max(1,creditUI.page));const start=(creditUI.page-1)*creditPageSize;
 $('creditInfo').textContent='عدد الحسابات: '+fmt(shown.length)+' | مرتبة من أعلى رصيد دائن إلى الأقل';
 $('creditRows').innerHTML=`<div class="tablewrap"><table><thead><tr><th>اسم المشترك</th><th>رقم الحساب</th><th>المنطقة</th><th>المحلة</th><th>الرصيد الدائن لصالح المشترك</th></tr></thead><tbody>${shown.slice(start,start+creditPageSize).map(({s,amount})=>`<tr><td>${esc(s.name||'لا توجد بيانات')}</td><td><bdi>${esc(s.account||'—')}</bdi></td><td>${esc(s.area||'—')}</td><td>${esc(s.mahala||'—')}</td><td><bdi>${fmt(amount)}</bdi> د.ع</td></tr>`).join('')||'<tr><td colspan="5">لا توجد أرصدة دائنة مطابقة.</td></tr>'}</tbody></table></div>`;
 $('creditPage').textContent=`صفحة ${fmt(creditUI.page)} من ${fmt(pages)}`;$('creditPrevious').disabled=creditUI.page<=1;$('creditNext').disabled=creditUI.page>=pages;
}
document.addEventListener('change',e=>{if(!creditVisible())return;if(e.target.id==='creditArea'){creditUI.area=e.target.value;creditUI.mahala=''}else if(e.target.id==='creditMahala')creditUI.mahala=e.target.value;else return;creditUI.query=$('creditSearch').value;creditUI.page=1;creditActivate()});
document.addEventListener('click',e=>{const b=e.target.closest('button');if(!b||!creditVisible())return;switch(b.id){case 'creditSearchBtn':creditUI.query=$('creditSearch').value;creditUI.page=1;break;case 'creditClear':Object.assign(creditUI,{area:'',mahala:'',query:'',page:1});$('creditSearch').value='';break;case 'creditPrevious':creditUI.page--;break;case 'creditNext':creditUI.page++;break;default:return}creditActivate()});
document.addEventListener('keydown',e=>{if(e.target.id==='creditSearch'&&e.key==='Enter'&&creditVisible()){e.preventDefault();e.stopImmediatePropagation();$('creditSearchBtn').click()}},true);
