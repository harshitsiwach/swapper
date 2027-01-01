import { launchPaths, siteHeaders } from './src/lib/routes.js';

export const config = {
  framework: 'vite',
  functions: { 'api/swapper.js': { maxDuration: 30, excludeFiles: 'dist/**' } },
  headers: [
    { source: '/(.*)', headers: Object.entries(siteHeaders).map(([key, value]) => ({ key, value })) },
    { source: '/assets/(.*)', headers: [{ key: 'Cache-Control', value: 'public, max-age=31536000, immutable' }] },
  ],
  rewrites: [
    // Unnamed groups leave the original query untouched, including Rift deposit lookups.
    { source: '/(rift|market-news|mint-check|invites|perps-release)(/.*)?', destination: '/api/swapper' },
    ...launchPaths.filter(path => path !== '/' && path !== '/index.html')
      .map(source => ({ source, destination: '/index.html' })),
  ],
};
