import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { apiRoutes } from './server.js';
import { buildAppShell } from './tools/pwa.js';

// Phone testing can expose the dev server on the LAN. Review the campaign from disk.
const localOnly = ['**/.swappy.local/**', '**/promo/bloodshot/**'];

export default defineConfig({
  envPrefix: ['VITE_RIFT_API_URL', 'VITE_SOLANA_RPC_URL', 'VITE_WALLETCONNECT_PROJECT_ID',
    'VITE_PRIVY_APP_ID', 'VITE_PRIVY_CLIENT_ID'],
  resolve: { alias: [{ find: /^buffer$/, replacement: 'buffer/' }] },
  build: {
    rollupOptions: {
      output: {
        onlyExplicitManualChunks: true,
        manualChunks(id) {
          if (id.includes('/node_modules/react-dom/') || id.includes('/node_modules/scheduler/')) return 'react-dom';
          if (/\/node_modules\/(motion-dom|motion-utils|framer-motion)\//.test(id)) return 'motion';
        },
      },
    },
  },
  plugins: [react(), buildAppShell(), {
    name: 'swapper-api',
    configureServer(server) { server.middlewares.use(apiRoutes); },
    configurePreviewServer(server) { server.middlewares.use(apiRoutes); },
  }],
  server: {
    port: 5173,
    fs: { deny: ['.env', '.env.*', '*.{crt,pem}', '**/.git/**', ...localOnly] },
    watch: { ignored: localOnly },
  },
  preview: { port: 4173 },
});
