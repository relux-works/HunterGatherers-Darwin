import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const root = path.dirname(fileURLToPath(import.meta.url));
const portable = path.resolve(root, '../..');
const output = path.join(portable, 'vendor');
await fs.mkdir(output, { recursive: true });
await fs.mkdir(path.join(portable, 'scripts/vendor'), { recursive: true });

for (const [platform, pkg, names, filename] of [
  [
    'browser',
    'livekit-client',
    'Room, RoomEvent, Track, ConnectionState, setLogLevel, createLocalAudioTrack',
    'vendor/livekit-browser.js'
  ],
  [
    'node',
    'livekit-server-sdk',
    'AccessToken, RoomServiceClient, TrackSource, WebhookReceiver',
    'scripts/vendor/livekit-server.mjs'
  ]
]) {
  const pkgInfo = JSON.parse(
    await fs.readFile(path.join(root, 'node_modules', pkg, 'package.json'), 'utf8')
  );
  await build({
    stdin: { contents: `export { ${names} } from '${pkg}';`, resolveDir: root },
    outfile: path.join(portable, filename),
    bundle: true,
    platform,
    format: 'esm',
    minify: true,
    target: platform === 'node' ? 'node22' : 'es2020',
    legalComments: 'eof',
    banner: {
      js: `/* ${pkg} ${pkgInfo.version}. Generated via tools/media-sdk. See LiveKit-NOTICES.txt. */`
    }
  });
}

// Preserve upstream package licenses, including dependencies included by the browser vendor bundle.
const visited = new Map();
async function collect(parent, name) {
  let search = parent,
    pkg,
    dir;
  for (;;) {
    dir = path.join(search, 'node_modules', name);
    try {
      pkg = JSON.parse(await fs.readFile(path.join(dir, 'package.json'), 'utf8'));
      break;
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
    }
    const next = path.dirname(search);
    if (next === search) throw Error('Missing SDK dependency ' + name);
    search = next;
  }
  const key = pkg.name + '@' + pkg.version;
  if (visited.has(key)) return;
  const files = (await fs.readdir(dir))
    .filter((n) => /^(licen[cs]e|notice|copyright)([.-]|$)/i.test(n))
    .sort();
  const notices = await Promise.all(files.map((n) => fs.readFile(path.join(dir, n), 'utf8')));
  if (key === '@bufbuild/protobuf@1.10.1') {
    // The npm tarball omits its Apache license file; retained verbatim from the upstream tag.
    notices.push(
      await fs.readFile(path.join(root, 'licenses/bufbuild-protobuf-1.10.1.txt'), 'utf8')
    );
    const varint = await fs.readFile(path.join(dir, 'dist/esm/google/varint.js'), 'utf8');
    notices.push(varint.split('/* eslint-disable')[0]);
  }
  if (!notices.length) throw Error('Missing license for ' + key);
  visited.set(key, key + ' — ' + pkg.license + '\n\n' + notices.join('\n'));
  for (const name of Object.keys(pkg.dependencies || {})) await collect(dir, name);
}
for (const name of ['livekit-client', 'livekit-server-sdk']) await collect(root, name);
const text = [...visited.keys()]
  .sort()
  .map((k) => visited.get(k))
  .join('\n\n');
await fs.writeFile(path.join(output, 'LiveKit-NOTICES.txt'), text + '\n');
