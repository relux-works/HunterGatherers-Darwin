import { once } from 'node:events';
import fs from 'node:fs/promises';
import path from 'node:path';
import { createRoomServer } from '../../Portable/scripts/server.mjs';
import { RoomClient } from '../../Portable/net/client.js';
import { legalActions } from '../../Portable/engine/index.js';

// A real browser seat enables the host's Start control. The SwiftUI test drives all native input.
const root = process.argv[2];
if (!root || !path.isAbsolute(root)) throw Error('Pass an absolute, new scratch directory.');
const tiles = JSON.parse(await fs.readFile(new URL('../../Specs/tile_db_new.json',import.meta.url)));
const data = path.join(root,'rooms'), dist = path.join(root,'web');
await fs.mkdir(path.join(dist,'data'),{recursive:true});
await fs.writeFile(path.join(dist,'data/tiles.json'),JSON.stringify(tiles));
const server = createRoomServer({dist,dataDir:data,pollMs:350,media:null,gameSeed:()=>6});
server.listen(0,'127.0.0.1'); await once(server,'listening');
const endpoint='http://127.0.0.1:'+server.address().port+'/';
// ATS on iOS 17+ restricts raw IP loads; only the simulator-facing URL uses the unqualified loopback host.
await fs.writeFile(path.join(root,'server-url'),'http://localhost:'+server.address().port+'/');
const records=new Map(),storage={getItem:k=>records.get(k),setItem:(k,v)=>records.set(k,v),removeItem:k=>records.delete(k)};
let lastMoveCount=-1;
// Only guarded public game facts from the other genuine authenticated seat reach CI output.
// The presence roster, room invitation, chat and membership credential stay in this fixture.
function observe(view) {
  const game=view?.game;
  if (!game || game.moves.length===lastMoveCount) return;
  lastMoveCount=game.moves.length;
  const tile=game.board.at(-1);
  console.log('Shared UI confirmation '+JSON.stringify({
    moves:game.moves.length,phase:game.phase,actor:game.current,
    x:tile.x,y:tile.y,rotation:tile.rotation,pass:legalActions(game).some(action=>action.id==='pass')
  }));
}
const peer=new RoomClient({endpoint,tiles,storage,onChange:observe});let joining=false;
const timer=setInterval(async()=>{
  if(joining||peer.view)return;
  joining=true;
  try {
    for(const entry of await fs.readdir(data)){
      if(!/^[A-Z2-9]{6}\.json$/.test(entry))continue;
      const room=JSON.parse(await fs.readFile(path.join(data,entry),'utf8'));
      if(room.phase==='lobby'&&room.players[0]?.name==='Swift UI'){
        await peer.join({code:room.code,name:'Browser'});break;
      }
    }
  } catch(e){console.error('UI fixture:',e.name);}finally{joining=false;}
},150);
process.on('SIGTERM',()=>{clearInterval(timer);peer.disconnect();server.closeAllConnections();server.close();});
