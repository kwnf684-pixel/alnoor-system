import {defineConfig} from 'vite';
import {fileURLToPath} from 'node:url';
export default defineConfig(({mode})=>({worker:{format:'es'},plugins:mode==='preview'?[{name:'isolated-preview-csp',transformIndexHtml(html){return html.replace(/connect-src [^;]+;/g,"connect-src 'self';").replace(/https:\/\/tjunkbstrwutlqglmfsx\.supabase\.co/g,'');}}]:[],build:{outDir:mode==='preview'?'dist-preview':'dist',rollupOptions:{input:{staff:fileURLToPath(new URL('./index.html',import.meta.url)),citizen:fileURLToPath(new URL('./citizen.html',import.meta.url))}}}}));
