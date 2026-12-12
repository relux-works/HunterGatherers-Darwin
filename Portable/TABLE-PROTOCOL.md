# Table communication wire contract v1

The portable game, Android and Apple room clients use the same HTTP service. Prefix the following paths with `/api/v1/`. Send the existing device seat credential in the Authorization Bearer header. Requests and replies are JSON. Browser credentials are excluded and all API responses use `Cache-Control: no-store`. A six-character code locates a room but does not authenticate its members.

## Additive room fields

Every authenticated room view includes `tableId` (opaque incarnation ID), `memberId` (the requesting seat), `players[].id` (stable within the table) and `voiceAvailable`. Numeric `seat` still indexes the current player list. Host transfer may change this index, not the member ID. Never derive any of these fields from a display name. Different members may choose the same name. An old server can omit these fields; the client then omits communication controls.

Pass `?projection=1` on room creation, join, start, move or GET. On a long poll combine it with `after`. The usual `view.record` remains intact. `view.projection` is null in the lobby; otherwise it includes `version:1`, `mode`, `rulesetVersion`, `board`, `players`, `current`, `phase`, `hand`, `remaining`, `winners`, `events`, `legalPlacements` and `legalActions`. The two legal-choice arrays contain only the requesting current player's valid options for the current phase. Board coordinates use x-right, y-down; a rotation of 0–3 counts clockwise quarter-turns. The server validates every submitted move independently of the projection. Hosts can use `scripts/projection.mjs` to project a local engine state for comparison.

## Chat

`GET rooms/CODE/chat?after=-1` returns the retained history immediately. A nonnegative cursor requests the suffix after that sequence. An up-to-date cursor waits for a new event or the server heartbeat timeout. The response is:

```json
{"chat":{"version":1,"head":3,"first":1,"reset":false,"events":[]}}
```

The example shows the heartbeat after cursor 3. Sequence numbers start at 1. An empty table has head 0 and first 1. Initial, pruned and ahead-of-server cursors return `reset:true` with the full retained suffix. Clear stale events on reset and request a full history on a new authenticated server epoch. A closed room returns 404. A departed seat returns 401, including for a poll that was pending during departure.

`POST rooms/CODE/chat` accepts this envelope:

```json
{"version":1,"id":"d53e6eb4-b567-4cec-9f31-f17c7f72bd55","base":1,"type":"text","text":"Follow the river","replyTo":1}
```

- Generate one fresh random ID per operation, using 8–80 ASCII letters, digits, hyphens or underscores. `base` is the chat head observed before sending. Keep both unchanged across retries and loss of acknowledgement.
- `text` requires a single plain-text line of 1–280 Unicode scalar values after trimming and NFC normalization. Control characters and bidi overrides are rejected. Render user content as plain text in every client.
- `reaction` takes one `reaction` token: `hello`, `nice`, `thanks` or `wait`.
- `pin` requires integer `x` and `y` naming a tile already placed on this table's board. Optional `text` follows the same scalar limit.
- Any type can include `replyTo`, an existing sequence number in the latest retained history. A client can show a one-hop preview. If the original is gone, show a generic earlier-message reference.
- Success returns `{event,head}`. The event includes `seq,id,memberId,name,at,type` and its type-specific fields and optional `replyTo`. `at` is Unix milliseconds. The server supplies sender, time and sequence.
- Repeating the same ID, sender, base and content returns the original event, across restart. Conflicting reuse returns 409. A base older than the 160-event retention window also returns 409; an evicted operation cannot silently become new when retried unchanged. Eight new events per member per ten seconds are accepted. Retries do not consume additional rate budget. 429 indicates temporary rate limiting, 422 an unknown pin or reply destination, and 400 malformed input.
- Chat does not change board revision or turn, and confirmed board changes do not rewrite chat. Do not send queued moves or chat automatically under a different seat or table incarnation.

## Voice

`POST rooms/CODE/voice` with `{"version":1}` returns:

```json
{"voice":{"version":1,"url":"wss://voice.example.org","room":"tc-<tableId>","identity":"<memberId>","expiresAt":0,"token":"<short-lived-media-grant>"}}
```

`expiresAt` is the actual UTC Unix timestamp in milliseconds. Use the official LiveKit client for the platform. Connect in listen-only mode with the microphone off and explicitly request device permission when the player chooses to speak. Retry a failed initial connection by obtaining a new grant. 503 means the server has no voice service configured. Players retain all non-media room functions. Never put a seat or media credential into messages, room codes, invitation URLs or diagnostics. Local peer volume, mute/hide preferences, unread position and push-to-talk are client-side controls. Leave communication on identity change and stop the microphone on backgrounding, interruption, disconnect or release of its hold gesture.

## Media webhook

Configure LiveKit to post its signed webhook with the raw body to `POST /api/v1/media/webhook`. The game verifies the JWT and payload digest with the official SDK. Reconnects or old still-valid admission grants for a departed seat are evicted from the corresponding media room. Deployment and credential setup are documented in [Hosting table chat and voice](TABLE-SERVER.md).
