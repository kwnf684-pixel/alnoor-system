import {jsPDF} from 'jspdf';

const arabic=/[\u0600-\u06ff\u0750-\u077f\u08a0-\u08ff]/;
const clean=v=>String(v??'مفقود').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g,'').trim()||'—';
function base64(bytes){let s='';for(let i=0;i<bytes.length;i+=8192)s+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(s);}
function weight(header){if(header==='ت')return .44;if(/الاسم|المشترك/.test(header)&&!/رقم/.test(header))return 1.8;if(/التسديد.*نص|تسديد \(نص|الوصف|التفاصيل/.test(header))return 1.9;if(/التاريخ|تاريخ|الحساب|رقم|الموقع|المحلة|المنطقة/.test(header))return 1.25;return 1;}

// The PDF is generated entirely on the user's device, with the Arabic font embedded.
export function createReportPdf(data,fontBuffer,onProgress=()=>{},logoBuffer){
 if(!Array.isArray(data.headers)||!Array.isArray(data.rows)||data.headers.length===0)throw Error('لا توجد بيانات للتصدير');
 if(!logoBuffer)throw Error('تعذر تحميل شعار الشركة المعتمد');
 const headings=['ت',...data.headers.map(clean)],landscape=headings.length>4,wide=headings.length>=9;
 const doc=new jsPDF({orientation:landscape?'landscape':'portrait',unit:'mm',format:wide?'a3':'a4',compress:true,putOnlyUsedFonts:true});
 doc.setProperties({title:clean(data.title||'تقرير النظام'),author:'شركة النور الثاقب للكهرباء',subject:data.watermark?clean(data.watermark):'تقرير رسمي'});
 const logo=new Uint8Array(logoBuffer);const logoProps=doc.getImageProperties(logo);const logoScale=Math.min(19/logoProps.width,19/logoProps.height);const logoW=logoProps.width*logoScale,logoH=logoProps.height*logoScale;
 doc.addFileToVFS('Amiri-Regular.ttf',base64(new Uint8Array(fontBuffer)));doc.addFont('Amiri-Regular.ttf','Amiri','normal');doc.setFont('Amiri','normal');
 const W=doc.internal.pageSize.getWidth(),H=doc.internal.pageSize.getHeight(),M=10,usable=W-M*2,bottom=H-13,lineHeight=4.7,bodySize=10.5,weights=headings.map(weight),weightSum=weights.reduce((a,b)=>a+b,0),widths=weights.map(x=>usable*x/weightSum);
 let y=0,page=0;const positions=[];let x=W-M;for(const w of widths){x-=w;positions.push(x);}
 function text(value,x,y,size=bodySize,align='right'){const s=clean(value);doc.setFontSize(size);doc.setR2L(false);doc.text(s,x,y,{align,isInputVisual:false,isInputRtl:arabic.test(s),isOutputVisual:true,isOutputRtl:false,isSymmetricSwapping:true});}
 function lines(value,width,size=bodySize){doc.setFontSize(size);return clean(value).split(/\r?\n/).flatMap(part=>doc.splitTextToSize(part||' ',Math.max(3,width-3)));}
 const headerLines=headings.map((h,i)=>lines(h,widths[i],10.5));const headerHeight=Math.max(9,Math.max(...headerLines.map(a=>a.length))*lineHeight+3);
 function paint(cells,height,header=false,alt=false){doc.setFillColor(...(header?[7,59,153]:alt?[239,244,252]:[255,255,255]));doc.setDrawColor(207,218,233);doc.setLineWidth(.2);doc.rect(M,y,usable,height,'FD');for(let i=0;i<cells.length;i++){const right=positions[i]+widths[i];doc.line(positions[i],y,positions[i],y+height);doc.setTextColor(...(header?[255,255,255]:[20,36,59]));for(let j=0;j<cells[i].length;j++){const v=cells[i][j];if(v)text(v,right-1.5,y+4.5+j*lineHeight,header?10.5:bodySize);}}y+=height;}
 function newPage(includeTable=true){if(page)doc.addPage(wide?'a3':'a4',landscape?'landscape':'portrait');page++;if(data.watermark){doc.setTextColor(153,100,0);text(data.watermark,W/2,H-6,10,'center');}doc.addImage(logo,'JPEG',M+(19-logoW)/2,9+(19-logoH)/2,logoW,logoH,'alnoor-company-logo','FAST');doc.setTextColor(7,59,153);text('شركة النور الثاقب للكهرباء',W-M,13,15);text(data.title||'تقرير النظام',W-M,21,13);doc.setTextColor(71,85,105);text('عدد السجلات: '+data.rows.length.toLocaleString('en-US'),W-M,28,11);let top=33;if(data.description){for(const part of lines(data.description,usable,10)){text(part,W-M,top,10);top+=lineHeight;}}doc.setDrawColor(232,185,20);doc.setLineWidth(.55);doc.line(M,top,W-M,top);y=top+3;if(includeTable)paint(headerLines,headerHeight,true);doc.setTextColor(71,85,105);text('صفحة '+page,M,H-6,10,'left');}
 newPage();
 if(!data.rows.length){doc.setTextColor(71,85,105);text('لا توجد نتائج مطابقة',W-M,y+8,12);y+=12;}
 for(let idx=0;idx<data.rows.length;idx++){
   const values=[String(idx+1),...headings.slice(1).map((_,i)=>data.rows[idx]?.[i])];const cells=values.map((v,i)=>data.preserveBlanks===true&&(v==null||v==='')?['']:lines(v,widths[i]));const max=Math.max(...cells.map(a=>a.length),1);let offset=0;
   while(offset<max){let available=Math.floor((bottom-y-2.5)/lineHeight);if(available<1){newPage();available=Math.floor((bottom-y-2.5)/lineHeight);if(available<1)throw Error('مساحة صفحة التقرير غير كافية');}const take=Math.min(max-offset,available);const part=cells.map(a=>a.slice(offset,offset+take));paint(part,Math.max(7,take*lineHeight+2.5),false,idx%2===1);offset+=take;if(offset<max)newPage();}
   if(idx%200===0||idx===data.rows.length-1)onProgress(idx+1,data.rows.length);
 }
 const cards=data.summary?.cards;
 if(Array.isArray(cards)&&cards.length){
   const columns=landscape?4:2,gap=4,cardWidth=(usable-gap*(columns-1))/columns;
   const tiles=cards.map(card=>[
    ...lines(card.title,cardWidth-6,12).map(value=>({value,size:12,heading:true})),
    ...lines('العدد '+card.count,cardWidth-6).map(value=>({value,size:bodySize})),
    ...lines('المبلغ '+card.amount,cardWidth-6).map(value=>({value,size:bodySize}))
   ]);
   const cardHeight=7+Math.max(...tiles.map(tile=>tile.length))*lineHeight;
   const summaryHeight=13+Math.ceil(cards.length/columns)*(cardHeight+gap)-gap;
   if(y+summaryHeight>bottom)newPage(false);
   y+=7;
   doc.setTextColor(7,59,153);text(data.summary.title,W-M,y,12);
   y+=6;
   for(const [index,tile] of tiles.entries()){
    const right=W-M-(index%columns)*(cardWidth+gap),top=y+Math.floor(index/columns)*(cardHeight+gap);
    doc.setFillColor(239,244,252);doc.setDrawColor(207,218,233);doc.setLineWidth(.2);
    doc.roundedRect(right-cardWidth,top,cardWidth,cardHeight,2,2,'FD');
    for(const [line,item] of tile.entries()){
     doc.setTextColor(...(item.heading?[7,59,153]:[20,36,59]));
     text(item.value,right-4,top+6+line*lineHeight,item.size);
    }
   }
 }
 return {buffer:doc.output('arraybuffer'),pageCount:page,rowCount:data.rows.length};
}
