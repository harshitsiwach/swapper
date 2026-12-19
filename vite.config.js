import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { marketNews } from './market-news.js';

// Dev/preview proxy: browser -> Vite -> https://api.rift.trade
// Avoids CORS issues locally and keeps any future API key server-side.
const riftProxy = {
  '/rift': {
    target: 'https://api.rift.trade',
    changeOrigin: true,
    rewrite: (path) => path.replace(/^\/rift/, ''),
  },
};

export default defineConfig({
  resolve: { alias: [{ find: /^buffer$/, replacement: 'buffer/' }] },
  plugins: [react(), {
    name: 'swappy-publisher-feeds',
    configureServer(server) { server.middlewares.use(marketNews); },
    configurePreviewServer(server) { server.middlewares.use(marketNews); },
  }],
  server: { proxy: riftProxy, port: 5173 },
  preview: { proxy: riftProxy, port: 4173 },
});
