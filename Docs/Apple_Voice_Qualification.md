# Apple incoming voice qualification

The existing manual Native Apple game workflow reuses its disposable iPhone Simulator after the ordinary gameplay checks. The `apple-voice-qualification` scheme hosts one iOS test in the actual game. The test joins a second seat through the room service and opens the production Apple voice client as a listener.

A private headless Chrome page publishes one live Web Audio oscillator through the bundled LiveKit SDK. It starts at zero gain. After the Apple guest observes decoded silence and acknowledges it through authenticated table chat, the source alternates 440 and 880 Hz every 1.5 seconds at gain 0.2. The Apple test requires the decoded 440 → 880 → 440 sequence. The two seats exchange a receipt before departure. The harness independently requires signed SFU events for both participants, exactly one microphone-source publication from the browser, zero publications from the listener and confirmation of the listener’s departure. Microphone and camera access are disabled in the synthetic page. This exercise qualifies incoming decoded audio on the tested simulator. Physical speakers, microphones, Bluetooth and human perception require device checks.

On an arm64 Mac with Xcode, a compatible iPhone Simulator, the pinned project generators, Node 22 and standard Google Chrome installed, run the following command at the repository root.

```sh
TUNDRA_QUALIFY_VOICE=1 .scripts/apple/check-mac.sh ios-test
```

The ordinary local `ios-test` command skips voice unless this environment flag is set. The hosted manual run enables it on its existing iPhone leg. It first runs a bounded `build-for-testing` for the voice scheme on the disposable simulator, before starting its room fixtures. Compiler diagnostics and the compiler exit status are visible. The later live test reuses the warmed DerivedData and Swift Package cache. It supplies the disposable endpoint and room code at that point. A private temporary directory holds the browser profiles and live test result bundle and is removed when the command exits. A failed native test can report its recognized `VoiceProofError` category from that case’s XCTest failure summary. Other live diagnostics stay private. LiveKit signaling, ICE, room traffic and the webhook stay on loopback. Private server credentials are generated in memory and excluded from the Xcode and browser environments.

The temporary macOS SFU is extracted from the Homebrew 1.14.0 arm64 Tahoe bottle identified by SHA-256 `a1fc2842ea39d6999ad14bb7ff6f46d0d925d3ee2cc82c486761ae66a7ce3c8d`. The downloader requests that immutable public GHCR object, checks its complete hash and extracts the server executable. No Homebrew installation or administrator privileges are required. The bundle fetch needs public network access before the loopback session begins. [Homebrew formula](https://formulae.brew.sh/formula/livekit)

## Linux controls

Use an existing LiveKit Server 1.14.0 executable and a Chromium or Chrome binary that can run headlessly on the local host. Set the three shell variables below to absolute paths. The scratch directory must already exist and belong to this test.

```sh
python3 .scripts/apple/voice-check.py linux --scratch "$VOICE_QA_SCRATCH" \
  --binary "$LIVEKIT_TEST_SERVER" --browser "$CHROME_TEST_BINARY"
```

The command runs two independent sessions with fresh seats and server credentials. In the first, the browser receiver must observe initially silent RTP and the actual tone sequence, acknowledge the source and leave. In the second, the publisher stays silent after the challenge. Sustained incoming RTP must produce a negative verdict for the sequence. Both sessions require zero listener publications. The Linux controls exercise the SFU, browser publisher, detector and causal handshake. The manual Xcode run supplies the separate Apple client result.
