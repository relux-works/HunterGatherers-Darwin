# Apple incoming voice qualification

The manual Native Apple game workflow runs the **Apple voice qualification** job on its own macOS runner. Select **browser** to exercise alternating tones and continuous silence with Portable’s locked Playwright and Chromium headless shell. Select **voice** to also check the production listener on a fresh iPhone Simulator. The default **full** selection runs the same media checks alongside ordinary Mac, iPhone and iPad gameplay and optimized builds on separate runners. The three jobs report independent results, and full qualification requires all three to pass.

A private Chromium page publishes one live Web Audio oscillator through the bundled LiveKit SDK. It starts at zero gain. After the Apple guest observes decoded silence and acknowledges it through authenticated table chat, the source alternates 440 and 880 Hz every 1.5 seconds at gain 0.2. The Apple test requires the decoded 440 → 880 → 440 sequence. The two seats exchange a receipt before departure. The harness independently requires signed SFU events for both participants, exactly one microphone-source publication from the browser, zero publications from the listener and confirmation of the listener’s departure. Microphone and camera access are disabled in the synthetic page. This exercise qualifies incoming decoded audio on the tested simulator. Physical speakers, microphones, Bluetooth and human perception require device checks.

On an Apple silicon Mac with Node 22 and Python 3, prepare the project’s private browser cache at the repository root. Only the simulator command additionally requires Xcode, an installed iPhone template and the pinned project generators.

```sh
export PLAYWRIGHT_BROWSERS_PATH="$PWD/.temp/apple/voice-browsers"
export npm_config_cache="$PWD/.temp/apple/voice-npm"
(cd Portable && npm ci --no-audit --no-fund && ./node_modules/.bin/playwright install --only-shell chromium)
mkdir -p "$PWD/.temp/apple/voice-controls"
python3 -B .scripts/apple/voice-check.py browser --scratch "$PWD/.temp/apple/voice-controls"
.scripts/apple/check-mac.sh ios-voice
```

The simulator command creates its own simulator from an installed iPhone template. It resolves public Swift packages and builds the test scheme before starting any private services. Compiler diagnostics remain visible. The live test uses the same DerivedData and package cache. The older combined local entry `TUNDRA_QUALIFY_VOICE=1 .scripts/apple/check-mac.sh ios-test` remains available.

Playwright starts a local headless shell using its normal launch API with Chromium sandboxing explicitly enabled. Each peer has an ephemeral browser context and an isolated driver process. The driver and browser receive no service credentials. Navigation only reaches the literal IPv4 loopback fixture; a trusted button click starts the audio clock before SDK import and signaling. The page denies microphone and camera access, and the browser verifies the actual selected SFU candidate on loopback. The native listener retains its localhost game endpoint. A browser receives 55 seconds to launch; clean browser closure is verified before a passing result is reported. [Playwright headless-shell installation](https://playwright.dev/docs/browsers#chromium-headless-shell) · [Playwright launch options](https://playwright.dev/docs/api/class-browsertype#browser-type-launch)

Live failures report a fixed stage such as `source-browser-launch`, `source-page-module`, `source-signaling`, `source-publication`, `source-ice` or `source-webhook`. A native test failure can also report its recognized `VoiceProofError` category. The browser and Xcode receive no SFU administration environment. Temporary profiles and the live result bundle are removed at exit.

The temporary macOS SFU is extracted from the Homebrew 1.14.0 arm64 Tahoe bottle identified by SHA-256 `a1fc2842ea39d6999ad14bb7ff6f46d0d925d3ee2cc82c486761ae66a7ce3c8d`. The downloader requests that immutable public GHCR object, checks its complete hash and extracts the server executable. No Homebrew installation or administrator privileges are required. The bundle fetch needs public network access before the loopback session begins. [Homebrew formula](https://formulae.brew.sh/formula/livekit)

## Linux controls

Use an existing LiveKit Server 1.14.0 executable and the same locked Playwright installation shown above. Set the variables below to absolute paths; the scratch directory must exist and belong to this test. A Linux-only `--browser` override accepts an explicitly supplied local qualification launcher where the lab shell needs host-specific libraries. macOS always uses the installed pinned shell.

```sh
python3 .scripts/apple/voice-check.py linux --scratch "$VOICE_QA_SCRATCH" \
  --binary "$LIVEKIT_TEST_SERVER"
```

The command runs two independent sessions with fresh seats and server credentials. In the first, the browser receiver must observe initially silent RTP and the actual tone sequence, acknowledge the source and leave. In the second, the publisher stays silent after the challenge. Sustained incoming RTP must produce a negative verdict for the sequence. Both sessions require zero listener publications. The Linux controls exercise the SFU, browser publisher, detector and causal handshake. The manual Xcode run supplies the separate Apple client result.
