# Jarvis with the phone as its brain: design

Date: 2026-12-11. Status: draft for the owner's approval.

## Intent and why

Jarvis is a desk robot: a Waveshare ESP32-S3-Touch-LCD-1.85C (round 360×360 screen,
microphone, speaker). Until now its brain was Claude Code on the Mac, reached over Wi-Fi
through `jarvis-bridge/`, and setup meant a Wi-Fi web page and a typed-in address.

The owner wants:

- an own phone app, so that pairing is elegant: the robot shows a QR code, he scans it,
  the app opens a setup screen, and robot and phone are linked over Bluetooth;
- the phone to be the brain: it listens, asks a model he configures (OpenAI, Anthropic,
  or a local model), can research on the web, and speaks the answer;
- a very nice, responsive, animated face on the robot with a wide range of emotions;
- room to grow the app later into his own harness with more tools, and an Android version.

Using his Claude or ChatGPT subscription from the app was considered and dropped: the
vendors' apps cannot be driven by another app, and subscription logins in third-party
apps are against the terms and billed per use anyway. The brain is a plain API call.

## Goals

1. Say "Jarvis", ask a question in English, hear a spoken English answer, with the phone
   in a pocket and locked.
2. Answers can use web research.
3. The model is configurable in the app: Anthropic, OpenAI-style (which covers OpenAI and
   local servers such as LM Studio and Ollama), each with address, key and model name.
   First target: local server `http://192.168.0.26:1234`, model `openai/gpt-oss-20b`.
4. First-time setup by QR code and Bluetooth, no Wi-Fi setup on the robot.
5. The Glow face: eyes, eyebrows, nose, mouth; emotions blend smoothly; it shows
   listening, thinking and speaking.

## Non-goals (this version)

- Android (kept possible: iPhone-only code sits behind a seam).
- Tools beyond web search and reading a page; acting on a computer; MCP servers.
- Subtitles or a full status bar on the robot. (A small phone-connected mark is wanted,
  see Design.)
- The robot working without the phone nearby.
- App Store release. This is a personal app on the owner's phone.
- Languages other than English.

## Anti-goals

- A face that stutters while Jarvis listens or speaks.
- A setup that needs typing addresses or codes.
- Losing the way back to the Mac bridge: the original firmware backup and the
  `jarvis-bridge/` code stay untouched. (The bridge is not a mode in this version.)
- Keys or tokens stored anywhere but the phone's secure storage.

## What the test build showed (2026-12-11)

A throwaway build lives in `spike-ble-voice/` (firmware fork, Mac test client, Flutter
test app). It is evidence, not product code.

- XiaoZhi v2.6.0 builds for this board with ESP-IDF release/v6.1 (installed at
  `esp-idf-v6.1/`; the older `esp-idf/` is a 6.3 development version and does not build it).
- "Jarvis" exists as a wake-word option (`wn9_jarvis_tts`) and triggered first time.
- Voice over Bluetooth LE works both ways: Opus, 16 kHz, 60 ms frames, about 20 kbit/s,
  no lost packets in 250, median spacing 60 ms, worst gap about 150 ms. Link settings:
  connection interval 30 ms, MTU 512.
- The same loop ran from a Flutter app on the owner's iPhone 16 Pro Max.
  the owner confirmed it kept running with the phone locked. That proves the app stays
  awake while packets keep arriving; it does not prove it survives the silent stretch
  while the model thinks.
- The face, drawn with LVGL objects over the stock UI, updates about 24 times a second
  idle, 17 to 21 while speaking, and fell to 9 while listening because the full-screen
  ring was redrawn every frame. A fix (redraw the ring less often, silence per-packet
  logging) is built but not yet measured.
- The robot's original firmware is backed up: `spike-ble-voice/backup/stock-xiaozhi-full-16mb.bin`.

## Approaches considered

How the voice travels and whose firmware runs on the robot:

1. **Fork XiaoZhi, add a Bluetooth link and our own face (chosen).** Audio, wake word,
   echo cancellation and this board already work; the display and the link to the brain
   are swappable parts in its code. Cost: we carry a large codebase we did not write.
2. **Own firmware from scratch.** Small and ours, but rebuilds audio, wake word and
   display handling for no visible gain, and loses the Mac bridge.
3. **Bluetooth for pairing only, voice over Wi-Fi to the phone.** Least firmware work,
   but iOS ends such a connection when the app is in the background.

The owner picked 1 ("keep XiaoZhi and just make our own UI UX").

Where the brain runs: on the phone (the owner's choice: "phone is typically stronger"), not
on the robot. Phone framework: Flutter (the owner's choice), iPhone first, Android later.

## Decisions the owner made

- Own phone app; QR code on the robot, scan, setup screen, Bluetooth link.
- Phone is the brain; model reached by API, configurable: OpenAI, Anthropic, local.
- First version: answer questions and do web research.
- Later: the app becomes a harness with tools; Android version.
- Keep XiaoZhi; our own UI on top.
- Face style "A · Glow": dark screen, glowing cyan line features.
- Flutter.
- English.
- The robot's screen must show whether the phone is connected. In the test build this
  was not visible at all. (Asked 2026-12-11, "save this for later": part of this
  design, not an immediate fix to the test build.)
- The robot gets its own settings page, on its touch screen, with a volume control and
  a way to show the QR code for the phone app to scan. (Same request, same timing.)

## Design

### Robot firmware (fork of XiaoZhi v2.6.0)

- **Link.** A third `Protocol` implementation over Bluetooth LE next to the two Wi-Fi
  ones. Same JSON messages as XiaoZhi's websocket protocol (hello, listen, stt, llm, tts,
  abort, mcp), so the firmware's conversation logic is untouched. One service with a
  notify characteristic (robot to phone) and a write-without-response characteristic
  (phone to robot); one header byte per packet (type, "more fragments").
- **Phone only.** This version has no Mac bridge mode (the owner's decision, 2026-12-11:
  "leave it out for now"). The robot must start and work with no Wi-Fi and no server
  check. The bridge may return later as a mode or as a "run on my Mac" tool in the app.
- **Pairing and security.** *(My call.)* On first start, or after a reset, the robot
  shows a QR code holding an app link with the robot's identity and a one-time secret.
  The app uses these to find the right robot and to bond with an encrypted link. After
  that only the bonded phone can connect. A long press on the robot's button forgets the
  phone and shows the code again.
- **Face.** A `Display` implementation in the Glow style from the mockups
  (`.superpowers/brainstorm/*/content/face-styles.html` and `device-screens-glow.html`):
  parametric eyes, brows, nose and mouth; twelve emotions (neutral, happy, laughing, sad,
  angry, surprised, curious, confused, scared, sleepy, wink, love) mapped from the
  emotion names the brain sends; blinking and idle gaze; states idle, connecting,
  listening, thinking, speaking. The mouth follows the actual loudness of the speech
  being played. *(My call; the test build fakes it.)*
- **Other screens** (as mocked): scan-me code, connecting, ready greeting, phone not
  nearby (dimmed dozing face plus one line), volume level on the rim, battery low. No
  subtitles, no status bar. *(My proposal; the owner saw the mockups and did not object.)*
- **Phone-connected mark.** Always visible on the face screen: a small mark that shows
  linked or not linked at a glance, without text. *(the owner's requirement; the form, for
  example a small glowing dot or link sign near the rim, is my proposal and gets mocked
  first.)*
- **Battery mark.** A battery level mark at the bottom of the face screen. *(the owner's
  requirement, 2026-12-11.)* The XiaoZhi board code for the 1.85C reads no battery level
  today; other Waveshare boards in the same codebase do. The builder must first confirm
  from the board's schematic that the battery voltage is wired to a readable pin. If it
  is not, the mark cannot show a level and the owner must be told before it is built.
- **Robot settings page.** Opened by touch on the robot's screen *(my proposal: a swipe
  or long touch on the face)*. Contains a volume control and "show QR code", which
  displays the pairing code again for the phone app. This replaces "long press forgets
  the phone" as the way to get the code back; forgetting the phone becomes an entry on
  this page. *(the owner's requirement; layout to be mocked first.)* This is step 2 work.
- **Smoothness target.** At least 20 face updates a second in every state, including
  listening and speaking. If LVGL objects cannot hold that, the builder may change how
  the face is drawn; the look is fixed, the technique is not.
- **Wake word** "Jarvis". Saying it while Jarvis speaks interrupts the answer.

### Phone app (Flutter, iPhone)

- **Setup flow.** Scanning the code opens the app (or the app's own scanner is used).
  Steps: confirm the robot, link over Bluetooth, choose the brain (kind, address, key,
  model), optional search key, test sentence, done. All of it can be changed later in
  settings. Volume and screen brightness are settings too.
- **Conversation loop.** Robot voice arrives as Opus; the app decodes it, turns speech
  into text, sends the conversation to the model, and turns the answer into speech sent
  back as Opus at 24 kHz. The answer is streamed and spoken sentence by sentence to keep
  the wait short. The app decides when the owner has stopped talking. *(My call.)*
  After an answer Jarvis keeps listening for a follow-up for a few seconds, then goes
  idle. *(My call, same as the stock behaviour.)*
- **Speech.** Apple's on-device recognition and a Premium (or Enhanced) Apple English
  voice, behind an interface so a provider's speech service or an on-device model can
  replace them. The owner chose the Premium Apple voice to start (2026-12-11); he found the
  compact voice robotic, so the app must not fall back to a compact voice silently. The
  setup flow tells him to download the voice in iOS Settings if it is missing.
- **Model access.** Two connectors: Anthropic Messages and OpenAI-style chat
  completions, both with tool calling and streaming. The loop is a tool loop from day one
  (model asks for a tool, app runs it, result goes back), so the later harness is an
  extension.
- **Tools.** `web_search` and `read_page`, run by the app, so they work with every
  model including local ones. The search service sits behind an interface and needs its
  own key. *(My call. Which service: builder's choice; default Brave Search.)*
- **Emotion.** The model is asked to tag each answer with one emotion from the list; the
  app strips the tag and sends it to the robot. *(My call.)*
- **Background.** The app holds the Bluetooth link with the phone locked (Bluetooth
  background mode) and runs the whole loop there. Working with the phone locked is a
  hard pass condition for step 1 (the owner's decision, 2026-12-11). The robot should keep
  a light stream of packets going while the model thinks, so iOS does not pause the app
  in the silence. *(My call on the mechanism.)*
- **Secrets** in the iOS Keychain. Local model addresses on the home network need the
  Local Network permission and plain-HTTP allowance for local addresses.
- **Look.** Dark, same cyan Glow language as the robot. Screens: setup, home (robot
  status, last exchange as text), settings. Detailed look to be mocked and shown to
  the owner before building.

### Order of work

1. **Jarvis answers.** Bluetooth link hardened; app does the full loop against the local
   model, phone locked. Face states wired to real events. Robot still set up the old way.
2. **Setup.** QR code, bonding, phone mode without Wi-Fi, setup flow, settings, the
   other robot screens.
3. **Research and providers.** Web tools, Anthropic and OpenAI connectors, polish.

Each step ends with something the owner can try.

## Constraints

- ESP-IDF release/v6.1. XiaoZhi's own rules in `AGENTS.md` apply to the fork (new board
  variant instead of changing the stock one, no board code in core modules).
- The robot's decode queue holds about 1.2 s of audio: the app must send speech at
  playing speed, not faster.
- The Flutter Bluetooth plugin used in the test (`flutter_blue_plus`) is free for
  personal use only.
- A local model at a home address answers only while the phone is on that network.
- the owner's Apple developer account is paid, so installed apps do not expire weekly.
- The robot runs on a battery.

## Known risks, to test first in step 1

- **Speech recognition and speech synthesis with the phone locked.** The Bluetooth link
  is allowed in the background; whether Apple's recognizer and voices run there for as
  long as an answer takes is not proven. Fallbacks: an on-device speech model in the
  app, or the provider's speech service.
- **Face smoothness while audio runs**, see target above.
- **Local model quality for tool use and emotion tags.**

## Left to the builder

- Bluetooth packet details, bonding mechanics, identifiers.
- How the face is drawn to meet the smoothness target.
- Opus library choice on the phone; end-of-speech detection method.
- App structure, state management, storage layout.
- Prompt wording for short spoken answers and emotion tags.
- Search service choice behind the interface.
