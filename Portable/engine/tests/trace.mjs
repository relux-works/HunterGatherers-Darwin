// Produce a deterministic complete match for the independent Swift comparison executable.
import fs from 'node:fs';
import {createGame, legalPlacements, applyMove, legalActions} from '../index.js';

const [, , catalogPath, seedArg = '42', playerCount = '2', mode = 'hg-classic'] = process.argv;
const tiles = JSON.parse(fs.readFileSync(catalogPath));
const count = Number(playerCount), seed = Number(seedArg);
let game = createGame({mode, players: Array.from({length:count}, (_,i) => 'Seat ' + i), seed, tiles});
const trace = {count, mode, regular:[game.hand, ...game.decks.regular], menhir:game.decks.menhir, turns:[]};
let choice = seed;
function pick(options) {
  choice = (Math.imul(choice, 1664525) + 1013904223) >>> 0;
  return options[choice % options.length];
}
while (game.phase !== 'finished') {
  const pos = pick(legalPlacements(game));
  const turn = {...pos, id:game.hand, current:game.current};
  game = applyMove(game, {type:'place', ...pos});
  const recall = legalActions(game).find(a => a.role === 'recall');
  if (recall) {
    turn.recalled = {x:recall.x,y:recall.y,connection:recall.connection};
    game = applyMove(game,{type:'action',id:recall.id});
  }
  const action = pick(legalActions(game));
  game = applyMove(game, {type:'action', id:action.id});
  trace.turns.push({...turn, role:action.role, connection:action.connection,
    scores:game.players.map(p=>p.score), meeples:game.players.map(p=>p.meeples), huts:game.players.map(p=>p.huts)});
}
console.log(JSON.stringify(trace));
