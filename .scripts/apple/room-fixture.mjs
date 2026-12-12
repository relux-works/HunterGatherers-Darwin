import { once } from 'node:events';
import http from 'node:http';
import fs from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { randomBytes } from 'node:crypto';
import path from 'node:path';
import { createRoomServer } from '../../Portable/scripts/server.mjs';
import { configuredMedia } from '../../Portable/scripts/media.mjs';
import { RoomClient } from '../../Portable/net/client.js';
import { legalActions, legalPlacements } from '../../Portable/engine/index.js';

// A real browser engine client shares the live HTTP room with the native Swift tests.
const scratch = process.argv[2];
const tiles = JSON.parse(await fs.readFile(new URL('../../Specs/tile_db_new.json', import.meta.url)));
const dist = path.join(scratch, 'web');
await fs.mkdir(path.join(dist, 'data'), { recursive: true });
await fs.writeFile(path.join(dist, 'data/tiles.json'), JSON.stringify(tiles));
const media = process.argv[3] === 'no-voice' ? null : configuredMedia({ LIVEKIT_URL: 'ws://127.0.0.1:7880', LIVEKIT_API_KEY: 'test',
  LIVEKIT_API_SECRET: randomBytes(32).toString('hex') });
const buildServer = () => createRoomServer({ dist, dataDir: path.join(scratch, 'rooms'), pollMs: 100, media });
let server = buildServer();
server.listen(0, '127.0.0.1'); await once(server, 'listening');
const port = server.address().port;
const endpoint = 'http://127.0.0.1:' + port + '/';
const memory = new Map(), storage = { getItem: k => memory.get(k), setItem: (k,v) => memory.set(k,v), removeItem: k => memory.delete(k) };
const peer = new RoomClient({ endpoint, tiles, storage });
// A test can hold a real, fully generated response in transit while the service restarts.
// Only the native client goes through this loopback proxy; the browser peer uses its ordinary HTTP client.
let gate, proxy, dropChat = false;
if (process.argv.includes('--hold-http')) {
  proxy = http.createServer((request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname;
    if (dropChat && path.endsWith('/chat')) { response.destroy(); return; }
    const match = gate && !gate.used && (gate.kind === 'board'
      ? request.method === 'GET' && /\/rooms\/[A-Z2-9]{6}$/.test(path)
      : request.method === 'POST' && path.endsWith('/'+gate.kind));
    const hold = match ? gate : null;
    if (hold) hold.used = true;
    const upstream = http.request(new URL(request.url, endpoint), {method:request.method,headers:request.headers}, async reply => {
      if (!hold) { response.writeHead(reply.statusCode,reply.headers); reply.pipe(response); return; }
      const chunks = [];
      for await (const bytes of reply) chunks.push(bytes);
      hold.prepared();
      await hold.release;
      if (!response.destroyed) { response.writeHead(reply.statusCode,reply.headers);response.end(Buffer.concat(chunks)); }
    });
    upstream.on('error',()=>response.destroy());
    request.pipe(upstream);
  });
  proxy.listen(0,'127.0.0.1');await once(proxy,'listening');
}
const clientPort = proxy?.address().port ?? port;
console.log(JSON.stringify({ endpoint: 'http://localhost:'+clientPort+'/' }));
for await (const line of createInterface({ input: process.stdin, terminal: false })) {
  const cmd = JSON.parse(line);
  if (cmd.op === 'stop') break;
  try {
    if (cmd.op === 'drop-chat' || cmd.op === 'restore-chat') {
      if (!proxy) throw Error('The timing proxy is required');
      dropChat = cmd.op === 'drop-chat';
    } else if (['hold-board','hold-voice','hold-chat'].includes(cmd.op)) {
      if(!proxy || gate)throw Error('invalid gate');
      let prepared, resume;
      const ready = new Promise(resolve=>{prepared=resolve}), release=new Promise(resolve=>{resume=resolve});
      gate={kind:cmd.op.slice(5),used:false,prepared,resume,ready,release};
    } else if (cmd.op === 'wait-held') {
      if(!gate)throw Error('missing gate');
      let timeout;
      try { await Promise.race([gate.ready,new Promise((_,no)=>{timeout=setTimeout(()=>no(Error('No response')),5000);})]); }
      finally { clearTimeout(timeout); }
    } else if (cmd.op === 'release') {
      gate.resume();gate=null;
    } else if (cmd.op === 'join') await peer.join({ code: cmd.code, name: 'Browser' });
    else if (cmd.op === 'offline') {
      const closed = once(server, 'close'); server.close(); server.closeAllConnections(); await closed;
    } else if (cmd.op === 'online') {
      server = buildServer(); server.listen(port,'127.0.0.1'); await once(server,'listening');
    } else if (cmd.op === 'turn') {
      const end = Date.now()+5000;
      while (peer.view?.game?.current !== peer.view?.seat && Date.now()<end) await new Promise(r=>setTimeout(r,15));
      const mark = legalPlacements(peer.view.game)[0];
      await peer.move({type:'place', ...mark});
      await peer.move({type:'action',id:legalActions(peer.view.game).find(x=>x.id==='pass').id});
    } else if (cmd.op === 'chat') {
      const base = endpoint+'api/v1/rooms/'+peer.view.code+'/chat';
      const opts = {headers:{Authorization:'Bearer '+peer.session.token}};
      const { chat }=await (await fetch(base+'?after=-1',opts)).json();
      const sent=await fetch(base,{method:'POST',headers:{...opts.headers,'Content-Type':'application/json'},body:JSON.stringify({
        version:1,id:crypto.randomUUID(),base:chat.head,type:'text',text:'From the browser'
      })});
      if(!sent.ok) throw Error('chat');
    }
    console.log(JSON.stringify({ok:true}));
  } catch { console.log(JSON.stringify({ok:false})); }
}
gate?.resume();proxy?.closeAllConnections();proxy?.close();peer.disconnect();
if (server.listening) { server.closeAllConnections(); server.close(); }
