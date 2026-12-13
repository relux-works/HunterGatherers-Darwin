// This disposable page has no microphone permission. The only sender is a
// Web Audio oscillator. Seats, grants, IDs and waveforms stay in memory.
const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const challenge = 'Apple listener checked silence';
const receipt = 'Apple received browser audio';
const confirmed = 'Browser confirmed Apple receipt';
const receiver = location.pathname === '/receiver';
const role = receiver ? 'listener' : 'source';
let stage = 'activation';
const notify = (stage, code) =>
  fetch('/status', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ stage, code })
  });
async function entering(next) {
  stage = next;
  await notify('pending-' + role + '-' + stage);
}

async function localTransport(track) {
  for (let attempt = 0; attempt < 80; attempt++) {
    const stats = await track.getRTCStatsReport();
    if (stats) {
      const selected = [...stats.values()].find((r) => r.type === 'transport' && r.selectedCandidatePairId)?.selectedCandidatePairId;
      for (const entry of stats.values()) {
        if (entry.type !== 'candidate-pair' || entry.state !== 'succeeded' ||
            (selected ? entry.id !== selected : !entry.nominated)) continue;
        const remote = stats.get(entry.remoteCandidateId);
        const ip = remote?.address || remote?.ip;
        if (!ip) continue;
        if (ip !== '127.0.0.1' && ip !== '::1' && ip !== '[::1]') throw Error('transport');
        return;
      }
    }
    await pause(125);
  }
  throw Error('transport');
}

async function main(context, resumed) {
  await Promise.all([resumed, entering('audio-context')]);
  if (context.state !== 'running') throw Error('audio-context');
  await entering('sdk-load');
  const { Room, RoomEvent, Track, setLogLevel } = await import('/sdk.js');
  setLogLevel('silent');
  await entering('config');
  const response = await fetch('/config', { cache: 'no-store' });
  if (!response.ok) throw Error('config');
  const config = await response.json();
  const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
  const api = async (path, body) => {
    const res = await fetch(config.game + '/api/v1/rooms' + path, {
      method: body ? 'POST' : 'GET',
      cache: 'no-store',
      headers: { Authorization: 'Bearer ' + token, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      ...(body ? { body: JSON.stringify(body) } : {})
    });
    if (!res.ok) throw Error(stage === 'admission' || stage === 'grant' ? stage : 'table');
    return res.json();
  };
  await entering('admission');
  const admission = receiver
    ? await api('/' + config.code + '/join', { name: 'Control listener' })
    : await api('', { name: 'Synthetic source', mode: 'tundra-clans' });
  const { code, memberId, tableId } = admission.view;
  const route = '/' + code;
  await entering('grant');
  const { voice } = await api(route + '/voice', { version: 1 });
  if (
    voice.identity !== memberId ||
    voice.room !== 'tc-' + tableId ||
    new URL(voice.url).hostname !== '127.0.0.1' || new URL(voice.url).origin !== config.signaling
  )
    throw Error('grant');
  const room = new Room();
  let track, other;
  room.on(RoomEvent.TrackSubscribed, (audio, _pub, peer) => {
    if (receiver && audio.kind === Track.Kind.Audio) {
      track = audio;
      other = peer.identity;
    }
  });
  room.on(RoomEvent.ParticipantDisconnected, (peer) => {
    if (!receiver && peer.identity === other) void notify('departure');
  });
  await entering('signaling');
  await room.connect(voice.url, voice.token, { autoSubscribe: true, rtcConfig: { iceServers: [] } });
  const head = async () => (await api(route + '/chat?after=-1')).chat;
  const send = async (text) =>
    api(route + '/chat', {
      version: 1,
      id: crypto.randomUUID(),
      base: (await head()).head,
      type: 'text',
      text
    });
  if (!receiver) {
    const osc = context.createOscillator(),
      gain = context.createGain(),
      sink = context.createMediaStreamDestination();
    gain.gain.value = 0;
    osc.frequency.value = 440;
    osc.connect(gain);
    gain.connect(sink);
    osc.start();
    await entering('publication');
    const publication = await room.localParticipant.publishTrack(sink.stream.getAudioTracks()[0], {
      name: 'synthetic',
      source: Track.Source.Microphone,
      dtx: false,
      red: false
    });
    await entering('ice');
    await localTransport(publication.track);
    await entering('webhook');
    await notify('source', code);
    stage = 'table';
    let cursor = -1,
      running = false;
    for (;;) {
      const { chat } = await api(route + '/chat?after=' + cursor);
      cursor = chat.head;
      for (const event of chat.events) {
        if (event.memberId === memberId) continue;
        if (event.text === challenge && !running) {
          const { view } = await api(route);
          if (view.players.length !== 2 || !view.players.some((p) => p.id === event.memberId))
            throw Error('membership');
          other = event.memberId;
          running = true;
          if (!config.silent) {
            const start = context.currentTime + 0.12;
            gain.gain.setValueAtTime(0.2, start);
            for (let n = 0; n < 100; n++) osc.frequency.setValueAtTime(n % 2 ? 880 : 440, start + n * 1.5);
          }
          await notify('challenge');
        } else if (event.text === receipt && event.memberId === other && running) {
          await send(confirmed);
          await notify('receipt');
        }
      }
    }
  }
  // The host-side control consumes exactly the same published RTP track as
  // the Apple test. No input device or physical output is opened.
  const until = Date.now() + 30_000;
  while (!track && Date.now() < until) await pause(80);
  if (!track) throw Error('subscribe');
  await entering('ice');
  await localTransport(track);
  stage = 'decoded-signal';
  const analyser = context.createAnalyser(),
    mute = context.createGain();
  mute.gain.value = 0;
  const element = track.attach();
  element.muted = true;
  document.body.append(element);
  await element.play();
  analyser.fftSize = 2048;
  analyser.smoothingTimeConstant = 0;
  const source = context.createMediaStreamSource(new MediaStream([track.mediaStreamTrack]));
  source.connect(analyser);
  analyser.connect(mute);
  mute.connect(context.destination);
  const buffer = new Float32Array(analyser.fftSize),
    bins = new Float32Array(analyser.frequencyBinCount);
  let quiet = 0,
    step = 0,
    matching = 0,
    started = 0,
    initialPackets,
    previousPackets = 0,
    inspected = 0,
    peak = 0,
    energy = 0;
  const deadline = Date.now() + 45_000;
  while (Date.now() < deadline) {
    await pause(100);
    const stats = await track.getRTCStatsReport();
    let packets = 0;
    for (const entry of stats?.values() || [])
      if (entry.type === 'inbound-rtp' && (entry.kind === 'audio' || entry.mediaType === 'audio')) {
        packets += entry.packetsReceived || 0;
        energy = Math.max(energy, entry.totalAudioEnergy || 0);
      }
    if (packets <= previousPackets) continue;
    previousPackets = packets;
    if (initialPackets === undefined) initialPackets = packets;
    analyser.getFloatTimeDomainData(buffer);
    analyser.getFloatFrequencyData(bins);
    let power = 0;
    for (const sample of buffer) power += sample * sample;
    const rms = Math.sqrt(power / buffer.length);
    peak = Math.max(peak, rms);
    if (!started) {
      quiet = rms < 0.006 ? quiet + 1 : 0;
      if (quiet >= 8 && packets - initialPackets >= 15) {
        await send(challenge);
        started = Date.now();
      }
      continue;
    }
    inspected++;
    const frequency = (f) => bins[Math.round((f * analyser.fftSize) / context.sampleRate)];
    const wanted = step === 1 ? 880 : 440,
      alternate = step === 1 ? 440 : 880;
    const signal = rms > 0.025 && frequency(wanted) > -42 && frequency(wanted) > frequency(alternate) + 9;
    matching = signal ? matching + 1 : 0;
    if (matching >= 3) {
      step++;
      matching = 0;
    }
    if (step === 3) {
      await send(receipt);
      let acknowledged = false;
      for (let n = 0; n < 40 && !acknowledged; n++) {
        acknowledged = (await head()).events.some(
          (event) => event.text === confirmed && event.memberId === other
        );
        if (!acknowledged) await pause(150);
      }
      if (!acknowledged) throw Error('receipt');
      await notify('decoded');
      break;
    }
    if (config.silent && Date.now() - started > 6500 && inspected >= 35) {
      if (step !== 0 || peak >= 0.006) throw Error('silent-control');
      await notify('rejected-silence');
      break;
    }
  }
  if (!config.silent && step !== 3) {
    await notify('diagnostic', {
      peak: Math.round(peak * 1000),
      energy: Math.round(energy * 1000),
      step,
      inspected
    });
    throw Error('decoded-signal');
  }
  await room.disconnect();
  await context.close();
}
function rejected(error) {
  const known = [
    'table',
    'grant',
    'membership',
    'subscribe',
    'receipt',
    'silent-control',
    'decoded-signal',
    'transport'
  ];
  void notify(
    role + '-' + (known.includes(error?.message) ? error.message : stage)
  );
}
const button = document.querySelector('#start');
button.addEventListener('click', (event) => {
  if (!event.isTrusted || !navigator.userActivation.isActive || button.disabled) return;
  button.disabled = true;
  try {
    const context = new AudioContext();
    // Both calls occur inside the trusted input task, before networking or imports.
    main(context, context.resume()).catch(rejected);
  } catch { stage = 'audio-context'; rejected(Error('audio-context')); }
});
button.dataset.ready = '';
