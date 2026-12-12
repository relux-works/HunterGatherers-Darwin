# Hosting table chat and voice

The standalone server ZIP includes the website, Node room server, chat storage, media grant issuer and deployment examples. Text chat runs with Node.js 22+ on the same host as the game. Voice is optional and uses a separate self-hosted LiveKit SFU. An unavailable microphone or media service leaves the board and chat usable. The game has no audio recording or transcription service.

## Game and chat

Extract the server ZIP into its own directory. Run one Node process with a persistent private room directory, outside the served `public/` tree.

```sh
HOST=127.0.0.1 PORT=8080 ROOM_DATA_DIR=/var/lib/tundra-clans/rooms node start.mjs
```

Serve the game through an HTTPS reverse proxy. Preserve Host and allow requests to wait at least 30 seconds. When the client lives at another origin, list its exact HTTPS origin in `ALLOWED_ORIGINS`. The shipped Android WebView origin is allowed by default. Keep room files and backups readable only by the service account.

## Add voice on one server

1. Install the upstream **LiveKit Server 1.14.0** binary for the host's OS/architecture, Python 3 and a TLS reverse proxy such as Caddy. Give the game and voice services separate DNS hostnames resolving to the public host.
2. Provision one long random LiveKit API key and a random secret of at least 32 characters in the operator's secret manager. Mount them as two service-readable private files. Keep their contents out of shell arguments, git, logs and public directories.
3. Set the following variables in the room service's environment. Supply the actual DNS name for the public WebSocket URL and adjust the file locations to the mounted secrets:

   ```sh
   export LIVEKIT_URL=wss://voice.example.org
   export LIVEKIT_API_URL=http://127.0.0.1:7880
   export LIVEKIT_API_KEY_FILE=/run/secrets/tundra/livekit-key
   export LIVEKIT_API_SECRET_FILE=/run/secrets/tundra/livekit-secret
   ```

4. Start LiveKit with the same two secret-file variables. The launcher combines them with the non-secret config in process memory. It connects membership webhooks to the room service. Then start the room service as above. Manage these two foreground processes using the host's ordinary service manager.

   ```sh
   python3 scripts/livekit.py --binary /opt/livekit/livekit-server serve \
     --config deploy/livekit-public.json \
     --webhook http://127.0.0.1:8080/api/v1/media/webhook
   ```

5. Set `GAME_DOMAIN` and `VOICE_DOMAIN` for Caddy and use the included `deploy/Caddyfile`. Expose TCP 80/443 for HTTPS and certificate issuance, UDP 7882 for WebRTC and TCP 7881 for its TCP fallback. The game HTTP port 8080 and media signaling port 7880 terminate locally. A public host must advertise a reachable media address. Configure TURN/TLS and its certificate when deploying to restrictive enterprise or mobile networks. Firewall rules, NAT, certificates and TURN reachability require verification on the chosen host. [LiveKit deployment](https://docs.livekit.io/transport/self-hosting/deployment/) and [port reference](https://docs.livekit.io/transport/self-hosting/ports-firewall/).

The Node service also accepts `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` from a secret-injecting process environment. Set either the file or direct form for a given setting. HTTPS/WSS is required outside loopback. Authentication for the SFU is independent of the seat credential. Voice grants expire after 90 seconds for initial admission; existing connected sessions may continue. A seat can request up to ten grants per minute. Grants permit subscribing and publishing a microphone to one incarnation of one room. Data messages, cameras, screen sharing and room administration are outside that grant. The application exchanges text over the durable room protocol. The SFU receives participants' audio over WebRTC; this setup does not add end-to-end encryption against the SFU operator. [LiveKit access grants](https://docs.livekit.io/frontends/reference/tokens-grants/).

When a lobby seat departs the room server asks LiveKit to remove its participant. Closing or expiring a table deletes its media room. LiveKit's verified participant-joined webhook also evicts a replayed grant for a removed member. Configure this webhook for production. During control-plane outages removal may be delayed, and an already issued short-lived credential can remain valid until expiration.

## Data and recovery

Back up `ROOM_DATA_DIR` as one unit. Game progress remains in the existing room record. The latest 160 confirmed chat events live in `chat/<tableId>.json`; writes use atomic replacement with private file permissions. The independent chat sequence does not advance a board revision. Eight new messages per member per ten seconds are accepted, including reactions and pins; retries of an already accepted payload do not count again. Long-poll waiters are bounded per table. On final departure or expiration, the server atomically renames the room record to a private retirement marker. The seat immediately becomes inaccessible; conversation cleanup retries if storage is temporarily unavailable and resumes on server restart. Recent chat activity extends the normal room retention period. A corrupt chat returns a recovery error without blocking play or overwriting its file.

The client keeps the four most recently cached conversations in device storage, with up to 160 events each. An unconfirmed outgoing operation is stored separately for its tab, so another tab reading the same table cannot erase it. If storage is denied, current history and pending text can remain only in memory. Offline views show confirmed history, and allow retrying the same operation once connected. A restored or truncated server history explicitly resets a stale cursor. Only verified room members can read history or participate. Device-only hiding of a member's messages or muting their sound does not alter anyone else's view. Do not share production room backups or recordings of network headers.

## Reproducible verification and SDKs

From `Portable/`:

```sh
npm ci
npm run build
node --test scripts/rooms.test.mjs scripts/table.test.mjs
npx playwright install chromium
python3 scripts/livekit.py --binary /opt/livekit/livekit-server test -- npm run test:media
```

The media test creates a fresh loopback-only SFU with random ephemeral credentials, starts a room server, opens two browser seats and checks real received Opus audio, controls and gameplay. It does not record audio. The private fixture shuts down both owned processes. A publicly deployed TLS/TURN path and real microphone/headphone behavior require separate device QA.

The application bundles LiveKit's official JavaScript browser SDK and server SDK. The browser only executes its module when someone joins voice. Both bundles and their license notices are checked in so normal builds and the standalone host need no runtime npm installation. To reproduce them from npm's pinned integrity-checked inputs:

```sh
cd tools/media-sdk
npm ci
npm run build
```

Browser SDK 2.26.3, server SDK 2.20.2 and esbuild 0.28.2 are pinned in that tool's lockfile. Upstream license texts are in `vendor/LiveKit-NOTICES.txt`. A copy of the Apache license for the protobuf 1.10.1 package, omitted from its tarball, comes from its [upstream tag](https://github.com/bufbuild/protobuf-es/blob/v1.10.1/LICENSE).

The browser publisher additionally limits its track subscriptions to the room service's current member IDs. A replaced seat has a new public member identity even when a client reuses a former admission credential. Removal uses the SFU's token-revocation timestamp where supported, in addition to the signed webhook check.
