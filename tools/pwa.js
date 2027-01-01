import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { brotliCompressSync, constants, gzipSync } from 'node:zlib';
import { launchPaths } from '../src/lib/routes.js';

const digest = input => createHash('sha256').update(input).digest('base64');

export function buildAppShell() {
  return {
    name: 'swapper-app-shell',
    apply: 'build',
    transformIndexHtml(html) {
      // Social crawlers need an absolute URL. Resolve it before hashing the
      // offline shell, never from a visitor's Host header.
      const domain = process.env.VERCEL_PROJECT_PRODUCTION_URL;
      const origin = process.env.SWAPPER_PUBLIC_ORIGIN || (domain && `https://${domain}`);
      if (!origin) return html;
      if (!origin.startsWith('https://') || new URL(origin).origin !== origin) {
        throw new Error('SWAPPER_PUBLIC_ORIGIN must be an HTTPS origin without a path or trailing slash.');
      }
      return html.replace('content="/swapper-share.jpg"', `content="${origin}/swapper-share.jpg"`);
    },
    writeBundle({ dir }, bundle) {
      const paths = new Set([
        'index.html', 'appearance.js', 'manifest.webmanifest', 'favicon.svg',
        'icons/apple-touch-icon.png', 'icons/icon-192.png', 'icons/icon-512.png', 'icons/maskable.png',
        'swappyhello.png', 'swappythink.png', 'swappyready.png', 'swappy_notices.txt',
      ]);
      // Follow only the shell and offline screens' static imports. Wallet SDKs
      // and thousands of optional artwork chunks must not gate installation.
      function include(chunk) {
        if (!chunk || paths.has(chunk.fileName)) return;
        paths.add(chunk.fileName);
        for (const name of chunk.imports) include(bundle[name]);
        for (const name of chunk.viteMetadata.importedCss) paths.add(name);
        for (const name of chunk.viteMetadata.importedAssets) paths.add(name);
      }
      // Sharing a component with a lazy screen can leave the entry chunk
      // without a facadeModuleId. Match the source, not a hashed filename.
      const offlineScreen = id => id?.endsWith('/src/Swapper.jsx') || id?.endsWith('/site/Site.jsx') ||
        id?.endsWith('/swappy/Swappy.jsx') || id?.endsWith('/perps/Perps.jsx') || id?.endsWith('/components/Predictions.jsx');
      for (const chunk of Object.values(bundle)) {
        if (chunk.type === 'chunk' && (chunk.isEntry || offlineScreen(chunk.facadeModuleId) ||
            chunk.moduleIds.some(offlineScreen))) {
          include(chunk);
        }
        if (chunk.fileName.endsWith('.woff2')) paths.add(chunk.fileName);
        if (/\.(js|css)$/.test(chunk.fileName)) {
          const data = chunk.type === 'chunk' ? chunk.code : chunk.source;
          // The shared bootstrap is small, but every cold visit needs it.
          if (chunk.isEntry || data.length > 10000) {
            writeFileSync(join(dir, `${chunk.fileName}.br`),
              brotliCompressSync(data, { params: { [constants.BROTLI_PARAM_QUALITY]: 5 } }));
            writeFileSync(join(dir, `${chunk.fileName}.gz`), gzipSync(data));
          }
        }
      }
      const files = Object.fromEntries([...paths].sort().map(path => [
        `/${path}`, `sha256-${digest(readFileSync(join(dir, path)))}`,
      ]));
      const source = readFileSync(new URL('../service-worker.js', import.meta.url), 'utf8');
      const script = `const files = ${JSON.stringify(files)};\nconst launchPaths = ${JSON.stringify(launchPaths)};\n${source}`;
      writeFileSync(join(dir, 'sw.js'), `const version = '${digest(script)}';\n${script}`);
    },
  };
}
