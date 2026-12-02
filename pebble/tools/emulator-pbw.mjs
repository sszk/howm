import { copyFile, mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { build } from 'esbuild';

const destination = resolve('build/PebbleHowmViewer-emulator.pbw');
const temp = await mkdtemp(join(tmpdir(), 'pebble-howm-fixture-'));
try {
  const production = await readFile('plugin.js', 'utf8');
  await build({
    entryPoints: ['phone/plugin.js'],
    inject: ['tools/emulator-files.mjs'],
    bundle: true,
    platform: 'neutral',
    mainFields: ['module', 'main'],
    format: 'iife',
    target: 'safari16',
    banner: {js: /^\/\*![\s\S]*?\*\//.exec(production)[0]},
    outfile: join(temp, 'plugin.js'),
  });
  await copyFile('build/PebbleHowmViewer.pbw', destination);
  execFileSync('zip', ['-q', destination, 'plugin.js'], {cwd: temp});
  console.log(destination);
} finally {
  await rm(temp, { recursive: true });
}
