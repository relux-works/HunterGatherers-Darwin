import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { once } from 'node:events';
import { randomBytes } from 'node:crypto';
import { chromium } from 'playwright';
import { TableVoice } from '../net/table-voice.js';
import { createRoomServer } from './server.mjs';
import { RoomServiceClient, TrackSource } from './vendor/livekit-server.mjs';

// Exercise the shipping UI with a real SFU and two independent browser seats. No test-only
// media or chat methods are added to the application, and seat/media grants are never logged.
test(
  'two browsers exchange authorized chat, tile pins and real microphone audio',
  { timeout: 100_000 },
  async (t) => {
    assert.ok(
      process.env.LIVEKIT_URL &&
        (process.env.LIVEKIT_API_SECRET || process.env.LIVEKIT_API_SECRET_FILE),
      'Run against the isolated LiveKit fixture described in TABLE-SERVER.md.'
    );
    assert.ok(
      Number(process.env.TUNDRA_TEST_GAME_PORT) > 0,
      'Use scripts/livekit.py test so the real SFU has the room service webhook configured.'
    );
    const dist = path.resolve(process.env.DIST_DIR || '../.temp/portable-dist');
    const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-media-ui-'));
    const server = createRoomServer({ dist, dataDir, pollMs: 350 });
    server.listen(Number(process.env.TUNDRA_TEST_GAME_PORT) || 0, '127.0.0.1');
    await once(server, 'listening');
    t.after(async () => {
      server.closeAllConnections();
      server.close();
      await fs.rm(dataDir, { recursive: true });
    });
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    const browser = await chromium.launch({
      args: [
        '--use-fake-ui-for-media-stream',
        '--use-fake-device-for-media-stream',
        '--autoplay-policy=no-user-gesture-required'
      ]
    });
    t.after(() => browser.close());
    async function seat(name) {
      const context = await browser.newContext({
        locale: name === 'Cedar' ? 'ru-RU' : 'en',
        permissions: ['microphone']
      });
      await context.addInitScript(() => {
        window.testPeers = [];
        window.testCaptures = 0;
        const acquire = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
        navigator.mediaDevices.getUserMedia = async (constraints) => {
          if (window.testDenyMic && constraints.audio)
            throw new DOMException('Denied by fixture', 'NotAllowedError');
          if (window.testPauseMic && constraints.audio)
            await new Promise((resolve) => {
              window.testResumeMic = resolve;
            });
          const stream = await acquire(constraints);
          if (constraints.audio) window.testCaptures++;
          window.testLastTrack = stream.getAudioTracks()[0] || null;
          return stream;
        };
        const Native = RTCPeerConnection;
        window.RTCPeerConnection = class extends Native {
          constructor(...args) {
            super(...args);
            window.testPeers.push(this);
          }
        };
      });
      const page = await context.newPage();
      page.setDefaultTimeout(12_000);
      await page.goto(base);
      await page.locator('[data-do=setup]:visible').click();
      await page.locator('[data-setup-tab=online]').click();
      await page.locator('[name=name]').fill(name);
      return page;
    }
    const host = await seat('Aurora'),
      guest = await seat('Cedar');
    await host.locator('#setup-form button[type=submit]').click();
    const code = (await host.locator('.network-code').innerText()).trim();
    await guest.locator('[data-room-tab=join]').click();
    await guest.locator('[name=code]').fill(code);
    await guest.locator('#setup-form button[type=submit]').click();
    await guest.locator('.network-code').waitFor();
    await Promise.all([host, guest].map((p) => p.locator('[data-table-open]:visible').click()));
    await guest.setViewportSize({ width: 320, height: 680 });
    await guest.locator('[data-talk=close]').click();
    let acknowledge;
    const held = new Promise((resolve) => {
      acknowledge = resolve;
    });
    await host.route(
      '**/api/v1/rooms/*/chat',
      async (route) => {
        const response = await route.fetch();
        await held;
        await route.fulfill({ response });
      },
      { times: 1 }
    );
    await host.locator('#table-message').fill('Northern lights');
    await host.locator('[data-talk=send]').click();
    await host.locator('#table-message').fill('A different draft');
    acknowledge();
    await host.waitForFunction(() => !document.querySelector('[data-talk=send]').disabled);
    assert.equal(await host.locator('#table-message').inputValue(), 'A different draft');
    await host.locator('#table-message').fill('');
    await guest.waitForFunction(() =>
      [...document.querySelectorAll('[data-table-badge]')].some(
        (b) => !b.hidden && b.textContent === '1'
      )
    );
    await guest.locator('[data-table-open]:visible').click();
    await guest.locator('.talk-line').filter({ hasText: 'Northern lights' }).waitFor();
    await guest.locator('.talk-line [data-reply]').first().click();
    await guest.locator('[data-reaction=nice]').click();
    await host.locator('.talk-line').filter({ hasText: 'Nice move' }).waitFor();
    await host.locator('.talk-parent').filter({ hasText: 'Northern lights' }).waitFor();
    await guest.locator('.talk-options summary').click();
    await guest.locator('[data-hide-member]').click();
    assert.equal(
      await guest.locator('.talk-author strong').filter({ hasText: 'Aurora' }).count(),
      0
    );
    await guest.locator('[data-hide-member]').click();
    await guest.locator('.talk-author strong').filter({ hasText: 'Aurora' }).waitFor();
    for (const page of [host, guest]) {
      const metrics = await page.locator('#table-talk').evaluate((dialog) => {
        const button = dialog.querySelector('[data-talk=send]'),
          css = getComputedStyle(button);
        const luminance = (rgb) =>
          rgb
            .match(/[0-9.]+/g)
            .slice(0, 3)
            .map(Number)
            .map((n) => n / 255)
            .map((n) => (n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4))
            .reduce((sum, n, i) => sum + n * [0.2126, 0.7152, 0.0722][i], 0);
        const a = luminance(css.color),
          b = luminance(css.backgroundColor);
        return {
          width:
            dialog.scrollWidth <= dialog.clientWidth &&
            document.documentElement.scrollWidth <= innerWidth,
          contrast: (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05),
          height: button.getBoundingClientRect().height
        };
      });
      assert.ok(metrics.width && metrics.contrast >= 4.5 && metrics.height >= 44);
      console.log(
        'Table accessibility probe',
        page.viewportSize().width,
        'px; send contrast',
        metrics.contrast.toFixed(2),
        'and height',
        metrics.height
      );
    }
    if (process.env.TUNDRA_SCREENSHOTS) {
      await fs.mkdir(process.env.TUNDRA_SCREENSHOTS, { recursive: true });
      await guest.screenshot({
        path: path.join(process.env.TUNDRA_SCREENSHOTS, 'table-chat-ru-mobile.png')
      });
    }
    for (const p of [host, guest]) {
      await p.locator('[data-talk=voice]').click();
      await p.locator('[data-talk=join]').click();
      await p.locator('[data-talk=mic]:enabled').waitFor();
      assert.equal(await p.locator('[data-talk=mic]').getAttribute('data-live'), 'false');
    }
    await guest.evaluate(() => {
      window.testDenyMic = true;
    });
    await guest.locator('[data-talk=mic]').click();
    await guest
      .locator('.talk-error')
      .filter({ hasText: /микрофону запрещён|microphone access was denied/i })
      .waitFor();
    assert.equal(await guest.locator('[data-talk=mic]').getAttribute('data-live'), 'false');
    await guest.evaluate(() => {
      window.testDenyMic = false;
    });
    // Delayed device permission must not expose a hot mic after release of a hold.
    await host.evaluate(() => {
      window.testPauseMic = true;
    });
    await host.locator('[data-talk=ptt]').focus();
    await host.keyboard.down('Space');
    await host.waitForFunction(() => typeof window.testResumeMic === 'function');
    await host.keyboard.up('Space');
    await host.evaluate(() => {
      window.testPauseMic = false;
      window.testResumeMic();
    });
    await host.waitForFunction(() => window.testLastTrack?.readyState === 'ended');
    assert.equal(await host.locator('[data-talk=mic]').getAttribute('data-live'), 'false');
    await host.locator('[data-talk=ptt]').focus();
    await host.keyboard.down('Space');
    await guest.waitForFunction(
      () =>
        [...document.querySelectorAll('.talk-person')].find((el) =>
          el.textContent.includes('Aurora')
        )?.dataset.mic === 'true'
    );
    await host.keyboard.up('Space');
    await guest.waitForFunction(
      () =>
        [...document.querySelectorAll('.talk-person')].find((el) =>
          el.textContent.includes('Aurora')
        )?.dataset.mic === 'false'
    );
    if (process.env.TUNDRA_SCREENSHOTS) {
      await fs.mkdir(process.env.TUNDRA_SCREENSHOTS, { recursive: true });
      await guest.screenshot({
        path: path.join(process.env.TUNDRA_SCREENSHOTS, 'table-voice-ru-mobile.png')
      });
      await host.screenshot({
        path: path.join(process.env.TUNDRA_SCREENSHOTS, 'table-voice-en-desktop.png')
      });
    }
    await host.locator('[data-talk=mic]').click();
    await guest.waitForFunction(
      () => document.querySelectorAll('audio[data-voice-member]').length === 1
    );
    await guest.waitForFunction(
      async () => {
        for (const pc of window.testPeers)
          for (const stat of (await pc.getStats()).values()) {
            if (
              stat.type === 'inbound-rtp' &&
              (stat.kind === 'audio' || stat.mediaType === 'audio') &&
              stat.packetsReceived > 0 &&
              stat.totalAudioEnergy > 0
            )
              return true;
          }
        return false;
      },
      null,
      { timeout: 18_000 }
    );
    // A real SFU mute and publication withdrawal release the owned device. Both
    // seats remain listening, and only a fresh explicit action starts another capture.
    const endpoint = new URL(process.env.LIVEKIT_API_URL);
    assert.ok(endpoint.protocol === 'http:' && endpoint.hostname === '127.0.0.1');
    const service = new RoomServiceClient(
      endpoint.origin,
      process.env.LIVEKIT_API_KEY,
      process.env.LIVEKIT_API_SECRET
    );
    const rooms = await service.listRooms();
    assert.equal(rooms.length, 1);
    const room = rooms[0].name;
    const findHost = async () =>
      (await service.listParticipants(room)).find((p) => p.name === 'Aurora');
    await guest.locator('[data-talk=mic]').click();
    await host.waitForFunction(
      () => document.querySelectorAll('audio[data-voice-member]').length === 1
    );
    const received = async () => {
      let packets = 0,
        energy = 0;
      for (const pc of window.testPeers)
        for (const report of (await pc.getStats()).values())
          if (report.type === 'inbound-rtp' && (report.kind || report.mediaType) === 'audio') {
            packets += report.packetsReceived || 0;
            energy += report.totalAudioEnergy || 0;
          }
      return { packets, energy };
    };
    for (const reason of ['mute', 'withdraw']) {
      const me = await findHost();
      const publication = me?.tracks.find((track) => track.source === TrackSource.MICROPHONE);
      assert.ok(publication && !publication.muted);
      const captures = await host.evaluate(() => window.testCaptures);
      if (reason === 'mute')
        await service.mutePublishedTrack(room, me.identity, publication.sid, true);
      else
        await service.updateParticipant(room, me.identity, {
          permission: { canSubscribe: true, canPublish: false, canPublishData: false }
        });
      await host.locator('.talk-error').filter({ hasText: 'Microphone stopped' }).waitFor();
      await host.waitForFunction(() => window.testLastTrack.readyState === 'ended');
      const mic = host.locator('[data-talk=mic]');
      assert.equal(await mic.getAttribute('aria-pressed'), 'false');
      assert.equal(
        await host.locator('.talk-person').filter({ hasText: 'Aurora' }).getAttribute('data-mic'),
        'false'
      );
      await guest.waitForFunction(
        () =>
          [...document.querySelectorAll('.talk-person')].find((p) =>
            p.textContent.includes('Aurora')
          )?.dataset.mic === 'false'
      );
      assert.equal(await host.locator('[data-talk=leave]:visible').count(), 1);
      const before = await host.evaluate(received);
      await host.waitForFunction(async (before) => {
        for (const pc of window.testPeers)
          for (const report of (await pc.getStats()).values())
            if (
              report.type === 'inbound-rtp' &&
              report.packetsReceived > before.packets &&
              report.totalAudioEnergy > before.energy
            )
              return true;
        return false;
      }, before);
      await host.locator('[data-talk=close]').click();
      assert.match(
        await host.locator('[data-talk=open-voice]').textContent(),
        /Microphone stopped/
      );
      await host.locator('[data-table-open]:visible').click();
      await host.locator('[data-talk=voice]').click();
      if (reason === 'withdraw')
        await service.updateParticipant(room, me.identity, {
          permission: {
            canSubscribe: true,
            canPublish: true,
            canPublishData: false,
            canPublishSources: [TrackSource.MICROPHONE]
          }
        });
      assert.equal(await host.evaluate(() => window.testCaptures), captures);
      await mic.click();
      await host.waitForFunction(
        () => document.querySelector('[data-talk=mic]').dataset.live === 'true'
      );
      await guest.waitForFunction(
        () =>
          [...document.querySelectorAll('.talk-person')].find((p) =>
            p.textContent.includes('Aurora')
          )?.dataset.mic === 'true'
      );
      assert.equal(await host.evaluate(() => window.testCaptures), captures + 1);
      // A release belonging to no active hold cannot mute a latched microphone.
      await host.locator('[data-talk=ptt]').dispatchEvent('pointerup');
      assert.equal(await mic.getAttribute('aria-pressed'), 'true');
    }
    await guest.locator('[data-talk=mic]').click();
    await guest.locator('[data-mute-member]').click();
    assert.ok(await guest.locator('audio[data-voice-member]').evaluate((el) => el.muted));
    await guest.locator('[data-mute-member]').click();
    await guest.locator('[data-peer-volume]').fill('35');
    assert.ok(
      await guest
        .locator('audio[data-voice-member]')
        .evaluate((el) => !el.muted && el.volume > 0 && el.volume < 0.4)
    );
    await guest.locator('[data-talk=deaf]').click();
    assert.ok(await guest.locator('audio[data-voice-member]').evaluate((el) => el.muted));
    await host.locator('[data-talk=mic]').click();
    await guest.waitForFunction(
      () =>
        [...document.querySelectorAll('.talk-person')].find((el) =>
          el.textContent.includes('Aurora')
        )?.dataset.mic === 'false'
    );
    await host.locator('[data-talk=leave]').click();
    await guest.waitForFunction(() => document.querySelectorAll('.talk-person').length === 1);
    // A background transition must release sound and any in-flight capture, then allow an explicit rejoin.
    await guest.evaluate(() => {
      Object.defineProperty(document, 'hidden', { value: true, configurable: true });
      document.dispatchEvent(new Event('visibilitychange'));
      delete document.hidden;
    });
    await guest.locator('[data-talk=join]:visible').waitFor();
    await guest.locator('[data-talk=join]').click();
    await guest.locator('[data-talk=mic]:enabled').waitFor();
    await guest.locator('[data-talk=leave]').click();
    for (const p of [host, guest]) await p.locator('[data-talk=close]').click();
    await host.locator('[data-do=start-room]').click();
    for (const p of [host, guest]) await p.locator('#game-screen [data-table-open]').click();
    await host.locator('#table-pin').selectOption('0,0');
    await host.locator('[data-talk=send]').click();
    await guest.locator('[data-pin-x="0"][data-pin-y="0"]').click();
    assert.equal(await guest.locator('#table-talk').isVisible(), false);
    assert.ok(await guest.locator('#board').isVisible());
    if (process.env.TUNDRA_TEST_GAME_PORT) {
      // The test SFU sends real signed webhooks to this server. Removing a seat terminates its
      // existing session and prevents continuing to listen using a still-unexpired old grant.
      const hostToken = randomBytes(32).toString('base64url'),
        guestToken = randomBytes(32).toString('base64url');
      async function api(url, seat, body) {
        const response = await fetch(base + 'api/v1/' + url, {
          method: 'POST',
          headers: { Authorization: 'Bearer ' + seat, 'Content-Type': 'application/json' },
          body: JSON.stringify(body)
        });
        assert.ok(response.ok);
        return response.json();
      }
      const room = (await api('rooms', hostToken, { name: 'Host', mode: 'hg-classic' })).view;
      const route = 'rooms/' + room.code;
      await api(route + '/join', guestToken, { name: 'Guest' });
      const { voice } = await api(route + '/voice', guestToken, { version: 1 });
      await guest.evaluate(async (grant) => {
        const { Room } = await import('./vendor/livekit-browser.js');
        window.testMediaRoom = new Room();
        await window.testMediaRoom.connect(grant.url, grant.token);
      }, voice);
      await api(route + '/leave', guestToken, {});
      await guest.waitForFunction(() => window.testMediaRoom.state === 'disconnected', null, {
        timeout: 12_000
      });
      await guest.evaluate(async (grant) => {
        const { Room } = await import('./vendor/livekit-browser.js');
        window.testMediaRoom = new Room();
        try {
          await window.testMediaRoom.connect(grant.url, grant.token);
        } catch {
          /* SFUs may reject before final join. */
        }
      }, voice);
      await guest.waitForFunction(() => window.testMediaRoom.state === 'disconnected', null, {
        timeout: 12_000
      });
    }
  }
);

// Drive publication/permission completion in a deliberately adversarial order. The
// genuine two-browser SFU test above covers the SDK and normal participant event path.
test('only the current owned microphone publication can retire a live capture', async (t) => {
  const prior = Object.getOwnPropertyDescriptor(globalThis, 'document');
  Object.defineProperty(globalThis, 'document', { value: new EventTarget(), configurable: true });
  t.after(() =>
    prior ? Object.defineProperty(globalThis, 'document', prior) : delete globalThis.document
  );
  const voice = new TableVoice(() => {}, { textContent: '' });
  let current,
    track,
    releasePublication,
    rejectNext = false;
  const peer = {
    identity: 'local',
    getTrackPublication: () => current,
    async publishTrack(t) {
      if (rejectNext) throw Error('Fixture rejected publication');
      await new Promise((resolve) => {
        releasePublication = resolve;
      });
      return { track: t, source: 'microphone' };
    },
    async unpublishTrack(t) {
      if (current?.track === t) current = null;
    }
  };
  voice.micSource = 'microphone';
  voice.room = {
    localParticipant: peer,
    remoteParticipants: new Map(),
    disconnect: async () => {}
  };
  voice.state = 'connected';
  voice.acquireMic = async () => {
    track = {
      mediaStreamTrack: { readyState: 'live' },
      stop() {
        this.mediaStreamTrack.readyState = 'ended';
      }
    };
    return track;
  };
  const publish = async () => {
    const pending = voice.toggleMic();
    await Promise.resolve();
    assert.equal(voice.micStarting, true);
    assert.equal(voice.microphone, false);
    assert.equal(voice.people[0].mic, false);
    current = { track, source: 'microphone', isMuted: false };
    return { pending, publication: current, finish: releasePublication };
  };
  const old = await publish();
  old.publication.isMuted = true;
  voice.publicationChanged(old.publication, peer, false);
  assert.equal(track.mediaStreamTrack.readyState, 'ended');
  old.finish();
  await old.pending;
  assert.equal(voice.state, 'connected');
  assert.equal(voice.error, 'voice.micStopped');
  assert.equal(voice.micBusy, false);
  assert.equal(voice.microphone, false);

  const fresh = await publish();
  fresh.finish();
  await fresh.pending;
  assert.equal(voice.microphone, true);
  assert.equal(voice.people[0].mic, true);
  for (const [event, member, removed] of [
    [old.publication, peer, true],
    [fresh.publication, { identity: 'remote' }, true],
    [{ ...fresh.publication, source: 'screen_share_audio' }, peer, true],
    [{ ...fresh.publication, isMuted: true }, peer, false],
    [fresh.publication, peer, false]
  ]) {
    voice.publicationChanged(event, member, removed);
    assert.equal(voice.microphone, true);
    assert.equal(voice.error, null);
  }
  await voice.startHold();
  voice.endHold();
  assert.equal(voice.microphone, true);
  current = null;
  voice.publicationChanged(fresh.publication, peer, true);
  assert.equal(track.mediaStreamTrack.readyState, 'ended');
  assert.equal(voice.state, 'connected');
  assert.equal(voice.microphone, false);

  rejectNext = true;
  await voice.toggleMic();
  assert.equal(track.mediaStreamTrack.readyState, 'ended');
  assert.equal(voice.localTrack, null);
  assert.equal(voice.error, 'voice.micError');
  assert.equal(voice.state, 'connected');

  rejectNext = false;
  const last = await publish();
  voice.leave();
  last.finish();
  await last.pending;
  assert.equal(track.mediaStreamTrack.readyState, 'ended');
  assert.equal(voice.state, 'left');
  assert.equal(voice.localTrack, null);

  // If the SDK cannot complete normal withdrawal, disconnect only voice.
  let disconnected = false;
  voice.room = {
    localParticipant: peer,
    remoteParticipants: new Map(),
    disconnect: async () => {
      disconnected = true;
    }
  };
  voice.state = 'connected';
  const uncertain = await publish();
  uncertain.finish();
  await uncertain.pending;
  peer.unpublishTrack = async () => {
    throw Error('Fixture unpublish unavailable');
  };
  await voice.mute();
  assert.equal(track.mediaStreamTrack.readyState, 'ended');
  assert.equal(disconnected, true);
  assert.equal(voice.state, 'left');
  assert.equal(voice.error, 'voice.disconnected');
});
