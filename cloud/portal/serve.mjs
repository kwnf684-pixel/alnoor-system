// Production server: serves only the built portal, never the source tree or database.
import {createServer} from 'node:http';
import {readFile,readdir,stat} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {join,extname} from 'node:path';
import {SUPABASE_URL} from './config.js';

const root=fileURLToPath(new URL('./dist/',import.meta.url));
const origin=new URL(SUPABASE_URL).origin,ws=origin.replace(/^https:/,'wss:');
const types={'.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.jpg':'image/jpeg','.jpeg':'image/jpeg','.png':'image/png','.webp':'image/webp','.svg':'image/svg+xml','.woff2':'font/woff2','.ttf':'font/ttf','.ico':'image/x-icon','.webmanifest':'application/manifest+json','.json':'application/json','.html':'text/html; charset=utf-8'};
const index=await readFile(join(root,'index.html'));
const citizen=await readFile(join(root,'citizen.html'));
const assets=new Map();for(const name of await readdir(join(root,'assets'))){if(!/^[A-Za-z0-9][A-Za-z0-9._ -]+$/.test(name)||!types[extname(name)])continue;const path=join(root,'assets',name);if((await stat(path)).isFile())assets.set('/assets/'+name,{path,type:types[extname(name)]});}
for(const name of ['company-logo.jpg','apple-touch-icon.png','app-icon-192.png','app-icon-512.png','app-icon-maskable.png','staff-manifest.webmanifest','citizen-manifest.webmanifest','release.json','sw.js','offline.html']){const path=join(root,name);if((await stat(path)).isFile())assets.set('/'+name,{path,type:types[extname(name)]});}
if(!assets.size)throw Error('Production assets are missing');
const common={
 'Content-Security-Policy':`default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: ${origin}; media-src 'self' data: blob: ${origin}; connect-src 'self' ${origin} ${ws} ${origin.replace('.supabase.co','.storage.supabase.co')}; worker-src 'self' blob:; font-src 'self'; frame-src https://www.openstreetmap.org; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'`,
 'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY','Referrer-Policy':'no-referrer','Permissions-Policy':'camera=(), microphone=(), geolocation=()','X-Robots-Tag':'noindex, nofollow','Strict-Transport-Security':'max-age=31536000'
};
function send(req,res,status,data,type='text/plain; charset=utf-8',cache='no-store'){const bytes=Buffer.isBuffer(data)?data:Buffer.from(data);res.writeHead(status,{...common,'Content-Type':type,'Content-Length':bytes.length,'Cache-Control':cache});res.end(req.method==='HEAD'?undefined:bytes);}
const server=createServer(async(req,res)=>{if(req.method!=='GET'&&req.method!=='HEAD'){res.setHeader('Allow','GET, HEAD');return send(req,res,405,'Method not allowed');}try{const path=decodeURIComponent(new URL(req.url,'http://localhost').pathname);if(path==='/health')return send(req,res,200,'OK');if(path==='/'||path==='/index.html'||path==='/staff.html')return send(req,res,200,index,'text/html; charset=utf-8');if(path==='/citizen.html')return send(req,res,200,citizen,'text/html; charset=utf-8');const asset=assets.get(path);if(!asset)return send(req,res,404,'Not found');return send(req,res,200,await readFile(asset.path),asset.type,(/^\/assets\//.test(path)?'public, max-age=31536000, immutable':'no-cache'));}catch{return send(req,res,400,'Bad request');}});
const port=Number(process.env.PORT||10000),host=process.env.ALNOOR_BIND_HOST||'0.0.0.0';
server.listen(port,host,()=>console.log('AlNoor portal ready'));
process.once('SIGTERM',()=>server.close(()=>process.exit(0)));
process.once('SIGINT',()=>server.close(()=>process.exit(0)));
