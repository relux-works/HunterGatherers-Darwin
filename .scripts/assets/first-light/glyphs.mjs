// Original line and silhouette drawings. Each subject uses the same 32 × 24 plate.
const silhouettes = {
  DEER: [
    'M3 11 7 9 15 9 20 7 22 3 25 4 25 7 29 8 28 10 24 10 21 15 18 16 17 22 15.5 22 15 16 11 15 8.5 18 7 22 5 22 6.5 16 7 14 4 13 1 11Z',
    '<path d="m23 5-2-4m1 2-3-1m6 3 2-4m-.5 2 3-1" fill="none" stroke="#432f27" stroke-width="1.25"/><path d="m20 9 2-4 1 1-2 5M8 11l8-1-2 2-6 1Z" fill="#edbc76"/>'
  ],
  MAMMOTH: [
    'M1 14 2 8 6 5 11 4 16 3 20 5 23 3 27 5 29 10 28 13 29 16 31 16 30 19 27 20 25 18 24 12 22 11 21 16 20 21 17 22 16 16 11 16 10 22 7 22 6 16 4 15 3 20 1 19 2 14Z',
    '<path d="M22 11q5 7 9-.5-.3 8-7 6" fill="#fff1bc"/><path d="M3.5 9q6-6 13-4l-3 2-7 1-2 3Zm13 0 2-2 2 2-1 4Z" fill="#a57550"/>'
  ],
  AUROCHS: [
    'M2 9 5 6 11 6 16 3 21 4 24 7 27 7 27 11 24 13 21 13 19 17 18 22 16 22 16 15 11 15 7 19 6 22 4 22 5 16 6 14 3 13 2 17 1 17Z',
    '<path d="M23 8q6 1 7-6 1 8-5 9M24 7q-4 0-5-5 0 6 4 7" fill="#ffe1a0"/><path d="M5 8 11 7 16 5 15 8 9 10 5 10Z" fill="#bc8756"/>'
  ],
  TIGER: [
    'M6 11C3 11 4 17 1 17Q-1 17-1 14c-2 7 3 8 6 3l2-4 4 .5 2 2-3 5.3 2 1 5.5-6 3.5.5 2.7 4.5 2-.7-1.4-6.1 1.1-2 3.6-.4 2.4-1.9-.3-2.3-2.2-1.1-.7-3-2.8.4-1.8-.7-1.5 2.1-2.7.7-3.1-.5-5.8-.6-4.4.4Z',
    '<path d="m8 7.7 2.4 4.5.4-5.2m2.8 0 2.3 4.5.2-4.3m3.3 0 1.8 4.2.6-4.3m2.1-.3.8 2.7 1.3-2.4m1.3 3.3 2 .2-1.9 1.3M3.3 16l2 .7-.7 1.3-2-.5Z" fill="#392f2a"/><path d="m27.2 10.1 2.8-.7-.5 2.1-2.6.7Z" fill="#fff1bc"/>'
  ],
  FISH: [
    'M1 6 9 9Q14 2 24 6l6 4v2l-5 3Q15 19 9 13l-8 3 2-5Z',
    '<path d="M10 10q8-5 14-2-7 0-12 4Z" fill="#b9ece1"/><circle cx="25" cy="10" r="1.2" fill="#fff2c0"/>'
  ],
  STONE: [
    'M8 20 10 6 15 2 20 4 23 19 19 22 10 22Z',
    '<path d="m11 7 4-4 2 2-2 15-5 1Z" fill="#f3cb8b"/><path d="m17 6 2 .8 2 12-4 1Z" fill="#957b60"/>'
  ],
  MUSHROOM: [
    'M13 13h5l1 7-3 2-4-2ZM3 12q2-9 12-10 10 1 15 10-5 4-13 3-8 .5-14-3Z',
    '<path d="M4.6 11q4-7 11-7 7 .1 12 7-10 3-23 0Z" fill="#d77348"/><path d="M8 9 11 6l3-.2-3 3Z" fill="#ffdd99"/>'
  ]
};

const scenes = {
  WILDFIRE:
    '<path d="M6 22q-5-8 3-15-1 7 2 7 6-12 5-14 9 5 5 12 3 0 5-5 6 12-3 15Z" fill="#ac442a"/><path d="M12 21q-2-6 4-10l1 6 4-4-1 8Z" fill="#ffe099"/>',
  PIT_TRAP:
    '<path d="m2 13 14-9 14 7-14 10Z" fill="#b77c48"/><path d="m6 13 10-6 10 4-10 7Z" fill="#453a30"/><path d="m6 9 9 6m-4-10 10 7m-1-9 7 5" fill="none" stroke="#f6ce83" stroke-width="1.6"/>',
  LOGBOAT:
    '<path d="M1 16q14 6 30-7-7 13-20 13-8-1-10-6Z" fill="#553a2b"/><path d="m9 12 14-9m-3 0 5-2-2 4m-10 4-4 5-3 1" stroke="#963f29" stroke-width="2.1" fill="none"/>',
  SHAMAN:
    '<path d="m5 21 7-13 9 .3 5 13Z" fill="#713f32"/><circle cx="16" cy="6" r="3" fill="#edb46e"/><path d="m25 21 3-15m-2 3 4-4M13 4l-3-3m5 2 1-3m2 4 3-4" fill="none" stroke="#514233" stroke-width="1.5"/>',
  HUNTING_TRAP:
    '<path d="m7 21 7-17m6 17 4-18M4 13l24-5" fill="none" stroke="#72533d" stroke-width="2.5"/><path d="M9 10q-5 13 5 8 5-4 0-9" fill="none" stroke="#e0b56d" stroke-width="2.4"/>'
};

export function glyph(name, x, y, width, flip = false) {
  const shape = silhouettes[name];
  const content = shape
    ? '<path d="' +
      shape[0] +
      '" fill="' +
      (name === 'TIGER' ? '#c8793f' : name === 'FISH' ? '#214c54' : '#513c32') +
      '"/>' +
      shape[1]
    : scenes[name];
  if (!content) throw Error('Unsupported First Light illustration: ' + name);
  return (
    '<g data-glyph="' +
    name +
    '" transform="translate(' +
    x.toFixed(2) +
    ' ' +
    y.toFixed(2) +
    ') scale(' +
    ((width / 32) * (flip ? -1 : 1)).toFixed(4) +
    ' ' +
    (width / 32).toFixed(4) +
    ') translate(-16 -12)" stroke-linejoin="round" stroke-linecap="round">' +
    (shape ? '<path d="' + shape[0] + '" stroke="#fff0bc" stroke-width="2.2" fill="#fff0bc"/>' : '') +
    content +
    '</g>'
  );
}
