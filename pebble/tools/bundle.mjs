import { readFile, readdir } from 'node:fs/promises';
import { build } from 'esbuild';

// Dependencies bundled from markdown-it (the lockfile pins these versions).
const runtimePackages = ['markdown-it', 'argparse', 'entities', 'linkify-it', 'mdurl', 'punycode.js', 'uc.micro'];
const licenses = await Promise.all(runtimePackages.map(async name => {
  const directory = 'node_modules/' + name;
  const license = (await readdir(directory)).find(file => /^licen[cs]e/i.test(file));
  if (!license) throw new Error('Missing license for ' + name);
  return name + '\n' + (await readFile(directory + '/' + license, 'utf8')).trim();
}));
licenses.push('Markdown Howm\n' + (await readFile('LICENSE-howm', 'utf8')).trim());
const banner = '/*!\n' + licenses.join('\n\n').replaceAll('*/', '* /') + '\n*/';

await Promise.all([
  build({
    entryPoints: ['phone/plugin.js'],
    bundle: true,
    platform: 'neutral',
    mainFields: ['module', 'main'],
    format: 'iife',
    target: 'safari16',
    banner: { js: banner },
    outfile: 'plugin.js',
  }),
  build({
    entryPoints: ['phone/pkjs.mjs'],
    bundle: true,
    format: 'iife',
    // The SDK uses webpack 1, whose parser only accepts ES2015.
    target: 'es2015',
    outfile: 'src/pkjs/index.js',
  }),
]);
