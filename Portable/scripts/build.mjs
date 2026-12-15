import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { assertNorthernPreview, northernPreviewAtlas } from './northern-preview.mjs';
import { classicAssets, northernAssets } from './classic-assets.mjs';

const portable = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const dist = path.resolve(process.argv[2] || path.join(portable, '../.temp/portable-dist'));
const required = [
  'index.html',
  'app.js',
  'styles.css',
  'manifest.webmanifest',
  'icons/icon-192.png',
  'icons/icon-512.png',
  'engine/index.js',
  'net/client.js',
  'table-talk.js',
  'table-talk.css',
  'vendor/livekit-browser.js',
  'vendor/LiveKit-NOTICES.txt'
];
for (const name of required) await fs.access(path.join(portable, name));
const catalog = await fs.readFile(path.join(portable, '../Specs/tile_db_new.json'), 'utf8');
if (!Array.isArray(JSON.parse(catalog).tiles)) throw Error('Canonical tile catalog is missing');
const worker = await fs.readFile(path.join(portable, 'scripts/worker.js'), 'utf8');

async function walk(dir, base = '') {
  const files = [];
  for (const entry of await fs.readdir(dir, { withFileTypes: true })) {
    if (
      entry.name.startsWith('.') ||
      ['tests', 'test', '__tests__'].includes(entry.name) ||
      /\.(test|spec)\./.test(entry.name)
    )
      continue;
    const relative = base + entry.name;
    if (entry.isDirectory())
      files.push(...(await walk(path.join(dir, entry.name), relative + '/')));
    else if (entry.isFile()) files.push(relative);
  }
  return files;
}

const paths = (await fs.readdir(portable, { withFileTypes: true }))
  .filter((e) => e.isFile() && /\.(html|js|css|webmanifest)$/.test(e.name))
  .map((e) => e.name);
for (const dir of ['engine', 'visuals', 'icons', 'net', 'vendor'])
  paths.push(...(await walk(path.join(portable, dir), dir + '/')));

const content = new Map();
for (const name of paths.sort()) content.set(name, await fs.readFile(path.join(portable, name)));
content.set('data/tiles.json', Buffer.from(JSON.stringify(JSON.parse(catalog))));
const legacy = await fs.readFile(path.join(portable, '../Specs/tile_db.json'), 'utf8');
content.set('data/tile_db.json', Buffer.from(JSON.stringify(JSON.parse(legacy))));
const dawnAnchors = await fs.readFile(path.join(portable, '../Specs/first_light_anchors.json'), 'utf8');
content.set('data/first-light-anchors.json', Buffer.from(JSON.stringify(JSON.parse(dawnAnchors))));
content.set('data/painted-clues.json', await fs.readFile(
  path.join(portable, '../HunterGatherers-iOS/App/Assets/painted-clues.json')
));
content.set('data/atelier-clues.json', await fs.readFile(path.join(portable, 'atelier-clues.json')));
for (const scheme of ['summer', 'ochre', 'snow', 'aurora']) {
  const overview = 'atelier-previews/' + scheme + '.webp';
  content.set(overview, await fs.readFile(path.join(portable, overview)));
}
for (const file of await walk(path.join(portable, 'atelier'))) {
  content.set('atelier/' + file, await fs.readFile(path.join(portable, 'atelier', file)));
}
for (const [name,data] of await classicAssets(path.dirname(portable))) content.set(name,data);
const northern = await northernAssets(path.dirname(portable));
for (const [name,data] of northern) content.set(name,data);
const overview = await fs.readFile(path.join(portable, 'northern-preview.png'));
assertNorthernPreview(overview, northernPreviewAtlas(northern));
content.set('northern-preview.png', overview);
content.set('LICENSE.txt', await fs.readFile(path.join(portable, '../LICENSE')));
const entries = [...content.keys()]
  .sort()
  .map((name) => [name, createHash('sha256').update(content.get(name)).digest('base64')]);
const release = createHash('sha256')
  .update(worker)
  .update(JSON.stringify(entries))
  .digest('hex')
  .slice(0, 20);
content.set(
  'sw.js',
  Buffer.from(
    'const RELEASE=' +
      JSON.stringify(release) +
      ';\nconst FILES=' +
      JSON.stringify(entries) +
      ';\n' +
      worker
  )
);

await fs.mkdir(path.dirname(dist), { recursive: true });
const stage = await fs.mkdtemp(path.join(path.dirname(dist), '.tundra-build-'));
try {
  for (const [name, data] of content) {
    await fs.mkdir(path.dirname(path.join(stage, name)), { recursive: true });
    await fs.writeFile(path.join(stage, name), data);
  }
  // An existing directory is replaced only if this builder created it.
  await fs.writeFile(path.join(stage, '.tundra-dist'), release + '\n');
  let old;
  const previous = await fs.lstat(dist).catch((error) => {
    if (error.code !== 'ENOENT') throw error;
    return null;
  });
  if (previous) {
    if (!previous.isDirectory()) throw Error('Output is not a directory.');
    const children = await fs.readdir(dist);
    // Gradle pre-creates an empty directory for generated Android assets.
    if (children.length) {
      const marker = await fs.readFile(path.join(dist, '.tundra-dist'), 'utf8').catch(() => '');
      if (!/^[0-9a-f]{20}\n$/.test(marker))
        throw Error('Existing directory is not a Tundra build.');
    }
    old = stage + '-previous';
    await fs.rename(dist, old);
  }
  try {
    await fs.rename(stage, dist);
  } catch (error) {
    if (old) await fs.rename(old, dist);
    throw error;
  }
  if (old) await fs.rm(old, { recursive: true });
} finally {
  await fs.rm(stage, { recursive: true, force: true });
}
console.log(
  'Built Tundra Clans ' + release + ' (' + entries.length + ' offline assets) in ' + dist
);
