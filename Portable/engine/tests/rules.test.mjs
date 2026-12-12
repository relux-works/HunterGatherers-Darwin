import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {catalogFor} from '../catalog.js';
import {buildTopology} from '../topology.js';
import {grasslandPoints, immediateScore} from '../scoring.js';
import {createGame, applyMove, exportGame, restoreGame, legalPlacements, legalActions} from '../index.js';

const currentTiles = JSON.parse(fs.readFileSync(new URL('../../../Specs/tile_db_new.json',import.meta.url)));
const legacyTiles = JSON.parse(fs.readFileSync(new URL('../../../Specs/tile_db.json',import.meta.url)));
function part(id, type, connects, assets = {}) { return {id, type, connects, assets}; }
function tile(id, deck, edges, connections, extra = {}) {
  return {id, deck, edges: Object.fromEntries([...('NESW')].map((dir,i) => [dir, edges[i]])), connections, ...extra};
}
function meadow(id, deck, extra = {}) {
  return tile(id, deck, Array(4).fill('GRASS'), [part(0,'GRASSLAND',[...'NESW'])], extra);
}
const game = (tiles, mode='hg-classic', players=['River','Snow'], seed=7) => createGame({tiles,mode,players,seed});
const place = (s, pos = legalPlacements(s)[0]) => applyMove(s, {type:'place',...pos});
const act = (s, id='pass') => applyMove(s,{type:'action',id});
const sampleBoard = (id,x,y,rotation=0) => ({id,x,y,rotation,occupant:null});

test('each shipped tile database can play through a full match and replay identically', () => {
  // Moving every turn proves the two shipped catalogs load; replay checks scores, reserves, deck and final board.
  for (const tiles of [currentTiles, legacyTiles]) {
    const s = game(tiles);
    let next = s, placed = 0;
    while (next.phase !== 'finished') {
      next = place(next);
      next = act(next, (legalActions(next).find(a => a.role === 'hut') || legalActions(next).find(a => a.role !== 'recall')).id);
      placed++;
      assert.ok(placed < tiles.tiles.length);
    }
    assert.ok(placed >= tiles.tiles.filter(t => t.deck === 'REGULAR').length);
    assert.deepEqual(restoreGame(JSON.parse(JSON.stringify(exportGame(next))), tiles), next);
    assert.equal(s.moves.length, 0);
    assert.equal(next.players[0].meeples, 5);
    assert.equal(next.players[0].huts, 3);
    assert.throws(() => act(next), /phase/);
  }
});

test('an occupied or isolated square, mismatching edge and wrong phase leave the original state intact', () => {
  const tiles = [tile('S','START',['RIVER','GRASS','GRASS','GRASS'],[part(0,'RIVER_SEGMENT',['N_CENTER'])]),meadow('G','REGULAR')];
  const s = game(tiles);
  const original = JSON.stringify(s);
  for (const pos of [{x:0,y:0},{x:7,y:8},{x:0,y:-1}]) {
    assert.throws(() => place(s,{...pos,rotation:0}), /Illegal tile placement/);
  }
  assert.throws(() => act(s), /phase/);
  const placed = place(s,{x:1,y:0,rotation:0});
  assert.equal(placed.board.length,2);
  assert.throws(() => place(placed), /phase/);
  assert.throws(() => act(placed,'hut:0'), /Illegal occupant/);
  assert.equal(JSON.stringify(s), original);
});

test('an occupied closed forest pays for distinct tiles and mushrooms and grants at most one bonus turn', () => {
  const forest = dir => [part(0,'FOREST',[dir], {menhir:true,mushrooms:1})];
  const tiles=[tile('S','START',['FOREST','GRASS','GRASS','GRASS'],forest('N')),
    tile('F','REGULAR',['GRASS','GRASS','FOREST','GRASS'],forest('S')),meadow('M','MENHIR')];
  const s = act(place(game(tiles),{x:0,y:-1,rotation:0}),'gatherer:0');
  assert.equal(s.hand,'M'); assert.equal(s.current,0); assert.equal(s.bonus,true);
  assert.equal(s.players[0].score,10); assert.equal(s.players[0].meeples,5);
  assert.equal(s.board[1].occupant,null);
  assert.deepEqual(act(place(s)).winners,[0]);
  const unoccupied = act(place(game(tiles),{x:0,y:-1,rotation:0}));
  assert.equal(unoccupied.bonus,true); assert.equal(unoccupied.players[0].score,0);
});

test('lake arms block fishers independently while huts share a single connected water system', () => {
  const tiles=[tile('L','START',['RIVER','GRASS','RIVER','GRASS'],[
    part(0,'RIVER_SEGMENT',['N_CENTER']),part(1,'RIVER_SEGMENT',['S_CENTER']),part(2,'LAKE',['CENTER'],{fish:4})
  ],{has_lake:true}),tile('R','REGULAR',['GRASS','GRASS','RIVER','GRASS'],[part(0,'RIVER_SEGMENT',['S_CENTER'],{fish:2})])];
  const placed=place(game(tiles),{x:0,y:-1,rotation:0});
  assert.equal(act(placed,'fisher:0').players[0].score,8);
  assert.equal(act(placed,'hut:0').players[0].score,6);
  const topo=buildTopology(placed.board,catalogFor(tiles));
  const [a,b]=[0,1].map(id=>topo.featureAt[0].get(id));
  assert.notEqual(a,b); assert.equal(a.system,b.system); assert.equal(a.system.lakes.size,1);
  assert.equal(a.open,0); assert.equal(b.open,1);
});

test('only the Tundra pack awards winter-camp points, with the same deck and legal moves', () => {
  const river = (id, deck) => tile(id, deck, Array(4).fill('RIVER'),[part(0,'RIVER_SEGMENT',['N_CENTER','E_CENTER','S_CENTER','W_CENTER'])]);
  const tiles=[river('S','START'),river('A','REGULAR')];
  const c=game(tiles), t=game(tiles,'tundra-clans');
  assert.equal(c.hand,t.hand); assert.deepEqual(legalPlacements(c),legalPlacements(t));
  assert.deepEqual(act(place(c),'hut:0').players.map(p=>p.score),[0,0]);
  const result=act(place(t),'hut:0');
  assert.deepEqual(result.players.map(p=>p.score),[1,0]);
  assert.ok(result.players[0].camp); assert.equal(result.board[1].winterCamp,true);
  assert.deepEqual(act(place(t)).winners,[0,1]);
});

test('a shaman recalls one friendly tribe member and preserves the previously offered targets', () => {
  const tiles=[meadow('S','START'), ...['A','B','C'].map(id=>meadow(id,'REGULAR',{special:'SHAMAN'}))];
  let s=act(place(game(tiles)),'hunter:0');
  s=act(place(s));
  s=place(s);
  assert.ok(!legalActions(s).some(a=>a.role==='hunter'));
  const recall=legalActions(s).find(a=>a.role==='recall');
  assert.equal(recall.id,'recall:1');
  const recovered=act(s,recall.id);
  assert.equal(recovered.players[0].meeples,5); assert.equal(recovered.phase,'action');
  assert.throws(()=>act(recovered,recall.id),/Illegal occupant/);
  assert.deepEqual(legalActions(recovered).map(a=>a.id),['pass']);
  assert.equal(act(recovered).phase,'finished');
});

test('a pit trap doubles nearby wildlife; a tiger eats the lower-value deer first and wildfire cancels the tiger', () => {
  const board=[sampleBoard('A',0,0),sampleBoard('B',3,0)];
  const wildlife=[{tile:0,animals:['DEER','MAMMOTH','TIGER']},{tile:1,animals:['DEER','AUROCHS']}];
  assert.equal(grasslandPoints(wildlife,board,[board[0]],false),10);
  assert.equal(grasslandPoints(wildlife,board,[board[0]],true),11);
  assert.equal(grasslandPoints(wildlife,board,[],false),6);
});

test('logboat counts unique lakes and the hunting trap removes only connected nearby animals', () => {
  const tiles=[
    meadow('S','START'),
    tile('T','REGULAR',Array(4).fill('GRASS'),[part(0,'GRASSLAND',[...'NESW'],{animals:['MAMMOTH']})],{special:'HUNTING_TRAP'}),
    tile('A','REGULAR',Array(4).fill('GRASS'),[part(0,'GRASSLAND',[...'NESW'],{animals:['DEER']})]),
  ];
  const board=[sampleBoard('A',0,0),sampleBoard('S',1,0),sampleBoard('A',2,0),sampleBoard('T',3,0)];
  const state={board,current:0,players:[{score:0}],events:[]};
  const catalog=catalogFor(tiles);
  immediateScore(state,buildTopology(board,catalog),catalog.byID.get('T'));
  assert.equal(state.players[0].score,4); assert.deepEqual(board[2].scavenged,[0]);
  assert.equal(board[0].scavenged,undefined);
  const water=tile('L','START',Array(4).fill('RIVER'),[part(0,'RIVER_SEGMENT',['N_CENTER']),part(1,'RIVER_SEGMENT',['S_CENTER'])],{has_lake:true,special:'LOGBOAT'});
  const lakeBoard=[sampleBoard('L',0,0),sampleBoard('L',0,1)];
  const lakes={board:lakeBoard,current:0,players:[{score:0}],events:[]};
  immediateScore(lakes,buildTopology(lakeBoard,catalogFor([water])),catalogFor([water]).start);
  assert.equal(lakes.players[0].score,4);
});

test('a replay checks the version, catalog, seed, seat count and every move before returning a game', () => {
  const s=game(currentTiles), saved=exportGame(place(s));
  assert.deepEqual(restoreGame(saved,currentTiles),place(s));
  assert.throws(()=>restoreGame({...saved,version:0},currentTiles),/version/);
  assert.throws(()=>restoreGame({...saved,mode:'unknown'},currentTiles),/version/);
  assert.throws(()=>restoreGame(saved,legacyTiles),/different tile set/);
  assert.throws(()=>restoreGame({...saved,seed:undefined},currentTiles),/record/);
  assert.throws(()=>restoreGame({...saved,moves:[{type:'place',x:0,y:0,rotation:0}]},currentTiles),/Illegal tile/);
  assert.throws(()=>game(currentTiles,'hg-classic',['one']),/two to five/);
  assert.throws(()=>game(currentTiles,'hg-classic',Array(6).fill('test')),/two to five/);
  assert.throws(()=>restoreGame({...saved,moves:Array(1000).fill({})},currentTiles),/record/);
});

test('art-only anchor edits leave the saved rule catalog compatible', () => {
  const match=game(currentTiles);
  const updated=structuredClone(currentTiles);
  updated.tiles[0].visual_anchors.features[0].x=.298;
  assert.equal(restoreGame(exportGame(match),updated).hand,match.hand);
  const changed=structuredClone(updated);
  changed.tiles[0].connections[0].assets.mushrooms+=1;
  assert.throws(()=>restoreGame(exportGame(match),changed),/different tile set/);
});
