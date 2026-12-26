import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// `npm run dev` shows the page at once after a change. It needs a running
// server, and the files that `tool/build.sh web` puts into public/.
const server = process.env.IAM_SERVER ?? 'http://127.0.0.1:8080';

export default defineConfig({
  plugins: [react()],
  // Data addresses would not pass the server's content policy.
  build: { assetsInlineLimit: 0, modulePreload: { polyfill: false } },
  server: { proxy: { '/api': server, '/v1': server } },
});
