import {defineConfig} from 'vite';
import {fileURLToPath} from 'node:url';
export default defineConfig({worker:{format:'es'},build:{rollupOptions:{input:{staff:fileURLToPath(new URL('./index.html',import.meta.url)),citizen:fileURLToPath(new URL('./citizen.html',import.meta.url))}}}});
