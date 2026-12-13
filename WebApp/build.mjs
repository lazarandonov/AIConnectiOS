//
//  build.mjs
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import { mkdir, rm, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import esbuild from 'esbuild';

const rootDir = dirname(fileURLToPath(import.meta.url));
const outDir = resolve(rootDir, '../AIconnectIOS/Resources/Web');

await rm(outDir, { recursive: true, force: true });
await mkdir(outDir, { recursive: true });

await esbuild.build({
  entryPoints: {
    app: resolve(rootDir, 'src/main.tsx'),
  },
  bundle: true,
  splitting: true,
  format: 'esm',
  platform: 'browser',
  target: ['safari18'],
  minify: true,
  outdir: outDir,
  define: {
    'process.env.NODE_ENV': '"production"',
  },
  loader: {
    '.css': 'css',
  },
});

await esbuild.build({
  entryPoints: {
    callback: resolve(rootDir, 'src/callback.ts'),
  },
  bundle: true,
  format: 'iife',
  platform: 'browser',
  target: ['safari18'],
  minify: true,
  outdir: outDir,
  define: {
    'process.env.NODE_ENV': '"production"',
  },
});

await esbuild.build({
  entryPoints: ['@tensorpass/aiconnect-react/pcmWorklet.js'],
  bundle: true,
  format: 'esm',
  platform: 'browser',
  target: ['safari18'],
  minify: true,
  outfile: resolve(outDir, 'pcmWorklet.js'),
});

const indexHtml = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, viewport-fit=cover" />
    <title>AI Connect iOS Notes</title>
    <link rel="stylesheet" href="/app.css" />
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/app.js"></script>
  </body>
</html>
`;

const callbackHtml = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Signing in…</title>
  </head>
  <body>
    <script src="/callback.js"></script>
  </body>
</html>
`;

await writeFile(resolve(outDir, 'index.html'), indexHtml, 'utf8');
await writeFile(resolve(outDir, 'callback.html'), callbackHtml, 'utf8');

console.log(`Built web assets to ${outDir}`);
