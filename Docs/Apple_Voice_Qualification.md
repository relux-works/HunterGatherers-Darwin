# Apple incoming voice qualification

The manual Native Apple game workflow starts this check on a fresh disposable iPhone Simulator. The default **full** selection continues with the existing Mac, iPhone and iPad gameplay checks even if this media check fails. Select **voice** to run just the same Apple qualification. The `apple-voice-qualification` scheme hosts one iOS test in the actual game. The test joins a second seat through the room service and opens the production Apple voice client as a listener.

A private headless Chrome page publishes one live Web Audio oscillator through the bundled LiveKit SDK. It starts at zero gain. After the Apple guest observes decoded silence and acknowledges it through authenticated table chat, the source alternates 440 and 880 Hz every 1.5 seconds at gain 0.2. The Apple test requires the decoded 440 → 880 → 440 sequence. The two seats exchange a receipt before departure. The harness independently requires signed SFU events for both participants, exactly one microphone-source publication from the browser, zero publications from the listener and confirmation of the listener’s departure. Microphone and camera access are disabled in the synthetic page. This exercise qualifies incoming decoded audio on the tested simulator. Physical speakers, microphones, Bluetooth and human perception require device checks.

On an arm64 Mac with Xcode, a compatible iPhone Simulator, the pinned project generators, Node 22 and standard Google Chrome installed, run the following command at the repository root.

```sh
.scripts/apple/check-mac.sh ios-voice
```

The focused command creates its own simulator from an installed iPhone template. It resolves public Swift packages and builds the test scheme before starting any private services. Compiler diagnostics remain visible. The live test uses the same DerivedData and package cache. The older combined local entry `TUNDRA_QUALIFY_VOICE=1 .scripts/apple/check-mac.sh ios-test` remains available.

The stock sandboxed Chrome process receives an empty temporary profile and private control pipes. The host navigates a specific tab and clicks its synthetic audio button with a trusted input event. The click starts the audio clock before asynchronous SDK, admission and signaling work. Browser page traffic and the WebSocket use the fixture’s literal IPv4 loopback listener. The simulator receives its original localhost game endpoint. The SFU accepts only local signaling and loopback ICE candidates, and the browser verifies the actual selected remote candidate. Chromium provides an explicit test switch for loopback ICE. [Chromium source](https://chromium.googlesource.com/chromium/src/+/main/content/public/common/content_switches.cc)

Live failures report a fixed stage such as `source-page-module`, `source-signaling`, `source-publication`, `source-ice` or `source-webhook`. A native test failure can also report its recognized `VoiceProofError` category. The browser and Xcode receive no SFU administration environment. Temporary profiles and the live result bundle are removed at exit.

The temporary macOS SFU is extracted from the Homebrew 1.14.0 arm64 Tahoe bottle identified by SHA-256 `a1fc2842ea39d6999ad14bb7ff6f46d0d925d3ee2cc82c486761ae66a7ce3c8d`. The downloader requests that immutable public GHCR object, checks its complete hash and extracts the server executable. No Homebrew installation or administrator privileges are required. The bundle fetch needs public network access before the loopback session begins. [Homebrew formula](https://formulae.brew.sh/formula/livekit)

## Linux controls

Use an existing LiveKit Server 1.14.0 executable and a Chromium or Chrome binary that can run headlessly on the local host. Set the three shell variables below to absolute paths. The scratch directory must already exist and belong to this test.

```sh
python3 .scripts/apple/voice-check.py linux --scratch "$VOICE_QA_SCRATCH" \
  --binary "$LIVEKIT_TEST_SERVER" --browser "$CHROME_TEST_BINARY"
```

The command runs two independent sessions with fresh seats and server credentials. In the first, the browser receiver must observe initially silent RTP and the actual tone sequence, acknowledge the source and leave. In the second, the publisher stays silent after the challenge. Sustained incoming RTP must produce a negative verdict for the sequence. Both sessions require zero listener publications. The Linux controls exercise the SFU, browser publisher, detector and causal handshake. The manual Xcode run supplies the separate Apple client result.
