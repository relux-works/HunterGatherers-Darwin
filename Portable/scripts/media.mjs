import fs from 'node:fs';
import {
  AccessToken,
  RoomServiceClient,
  TrackSource,
  WebhookReceiver
} from './vendor/livekit-server.mjs';

export const mediaRoom = (id) => 'tc-' + id;

function setting(env, name) {
  if (env[name] && env[name + '_FILE']) throw Error('Choose one source for ' + name);
  return env[name + '_FILE'] ? fs.readFileSync(env[name + '_FILE'], 'utf8').trim() : env[name];
}

function mediaURL(raw, privateAPI = false) {
  let url;
  try {
    url = new URL(raw);
  } catch {
    throw Error('Invalid LiveKit endpoint configuration.');
  }
  const local = ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname);
  const secure = privateAPI ? 'https:' : 'wss:';
  const loopback = privateAPI ? 'http:' : 'ws:';
  if (
    (url.protocol !== secure && !(url.protocol === loopback && local)) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash
  )
    throw Error('Invalid LiveKit endpoint configuration.');
  return url.href.replace(/\/$/, '');
}

export function configuredMedia(env = process.env) {
  const url = env.LIVEKIT_URL;
  const key = setting(env, 'LIVEKIT_API_KEY'),
    secret = setting(env, 'LIVEKIT_API_SECRET');
  if (!url && !key && !secret) return null;
  if (!url || !key || !secret)
    throw Error('Configure LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET together.');
  const publicURL = mediaURL(url);
  const privateURL = mediaURL(env.LIVEKIT_API_URL || publicURL.replace(/^ws/, 'http'), true);
  const service = new RoomServiceClient(privateURL, key, secret);
  const receiver = new WebhookReceiver(key, secret);
  const issued = new Map();

  function cleanup(call, kind) {
    // Committed game operations remain independent of LiveKit availability.
    const attempt = (remaining) =>
      call().catch((error) => {
        if (error?.code === 'not_found' || error?.status === 404) return;
        if (remaining > 0)
          setTimeout(() => attempt(remaining - 1), (4 - remaining) * 1_000).unref();
        else console.warn('LiveKit cleanup unavailable:', kind);
      });
    return attempt(2);
  }

  return {
    async grant(table, member) {
      const now = Date.now();
      for (const [id, entry] of issued) if (now - entry.since >= 60_000) issued.delete(id);
      const entry = issued.get(member.id) || { since: now, count: 0 };
      if (++entry.count > 10)
        throw Object.assign(Error('Too many voice reconnects. Try again shortly.'), {
          status: 429
        });
      issued.set(member.id, entry);
      const room = mediaRoom(table),
        seconds = 90;
      const access = new AccessToken(key, secret, {
        identity: member.id,
        name: member.name,
        ttl: seconds
      });
      access.addGrant({
        roomJoin: true,
        room,
        canSubscribe: true,
        canPublish: true,
        canPublishData: false,
        canPublishSources: [TrackSource.MICROPHONE],
        canUpdateOwnMetadata: false
      });
      return {
        version: 1,
        url: publicURL,
        token: await access.toJwt(),
        room,
        identity: member.id,
        expiresAt: now + seconds * 1000
      };
    },
    remove(table, id) {
      return cleanup(
        () =>
          service.removeParticipant(mediaRoom(table), id, {
            revokeTokenTs: BigInt(Math.floor(Date.now() / 1000) + 1)
          }),
        'participant'
      );
    },
    close(table) {
      return cleanup(() => service.deleteRoom(mediaRoom(table)), 'room');
    },
    async webhook(raw, authorization, allowed) {
      let event;
      try {
        event = await receiver.receive(raw, authorization);
      } catch {
        throw Object.assign(Error('Invalid media webhook.'), { status: 401 });
      }
      if (event.event !== 'participant_joined') return;
      const room = event.room?.name,
        id = event.participant?.identity;
      if (!/^tc-[0-9a-f]{32}$/.test(room || '') || !id) return;
      if (!allowed(room.slice(3), id)) await this.remove(room.slice(3), id);
    }
  };
}
