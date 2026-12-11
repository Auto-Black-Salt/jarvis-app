# Jarvis Answers (step 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Say "Jarvis", ask a question in English, and hear a spoken answer from the local model, with the iPhone locked.

**Architecture:** The robot runs a fork of XiaoZhi v2.6.0 with a Bluetooth LE voice link and the Glow face. A Flutter iPhone app is the brain: it decodes the robot's Opus voice, recognizes speech with Apple's on-device recognizer, streams a reply from an OpenAI-style model server, and sends Apple-synthesized speech back as Opus. The app's model call is a tool loop with no tools yet.

**Tech Stack:** ESP-IDF release/v6.1, C++ (XiaoZhi, NimBLE, LVGL 9.5); Flutter 3.44 / Dart 3.12, Swift (speech seam), `flutter_blue_plus`, libopus via FFI.

**Spec:** `docs/design.md`. This plan covers only "Order of work" step 1. QR pairing, bonding, phone-only boot, robot settings page, connection and battery marks, web tools, and the Anthropic connector are steps 2 and 3 and get their own plans.

**Reference, not product code:** `spike-ble-voice/` holds a working throwaway of the link, the face, and a phone echo app. Port ideas and proven values from it; do not build on its files.

## Global Constraints

- ESP-IDF release/v6.1 at `apps/esp/esp-idf-v6.1/`. The older `apps/esp/esp-idf/` does not build this firmware.
- XiaoZhi's `AGENTS.md` rules apply to the fork: a new build variant, never changed pins or the stock variant; no board code in core modules; callbacks that touch app state go through `Application::Schedule()`; nothing is sent from a timer callback.
- Shell on this Mac: run commands as `/bin/bash --noprofile --norc -c '...'` with `LC_ALL=en_US.UTF-8`; the interactive profile breaks `cd`.
- Firmware build: `source ../esp-idf-v6.1/export.sh && python scripts/build.py waveshare/esp32-s3-touch-lcd-1.85c --name esp32-s3-touch-lcd-1.85c-jarvis --wake-word wn9_jarvis_tts`. Flash only the app: `esptool --chip esp32s3 -p /dev/cu.usbmodem101 -b 921600 write-flash 0x20000 build/xiaozhi.bin` (first flash of a variant: all files in `build/flash_args`). Never write to `0x9000` (settings).
- Voice format: Opus, mono, 60 ms frames. Robot to phone 16 kHz. Phone to robot 24 kHz.
- The robot buffers about 1.2 s of incoming speech: the app sends speech at playing speed, never more than 300 ms ahead.
- Bluetooth service `6a760001-2c4b-4b5e-9d1a-4a5256495301`; robot-to-phone notify characteristic `6a760002-…`; phone-to-robot write-without-response characteristic `6a760003-…` (same suffix). Advertised name `Jarvis`.
- Packet header, one byte: bits 0–1 type (`0` Opus frame, `1` JSON, `2` ping); bit 7 "more fragments follow". Only JSON is fragmented. JSON messages are XiaoZhi's websocket messages (`docs/websocket.md` in the firmware repo) plus the two this plan adds.
- English only. Wake word "Jarvis".
- Face: at least 20 updates a second in every state. No subtitles, no status bar.
- Working with the phone locked is a hard pass condition.
- Voice: Premium or Enhanced Apple English voice. A compact voice is never used without a visible warning in the app.
- Keys and tokens only in the iOS Keychain.
- `flutter_blue_plus` is used under its personal-use licence (`License.nonprofit`).
- Two git repositories, both new: `apps/esp/jarvis-firmware/` and `apps/esp/jarvis-app/`. Commit after every task. No remote.
- Task tracking with `bd` (beads), one issue per task.

## Review Focus

1. **Phone goes out of range mid-answer.** The robot returns to idle within 5 s; the app reconnects by itself when back in range; neither side stays stuck in "speaking". Test in Task 9 (fake link drops) and hardware check in Task 10.
2. **Model server unreachable, slow, or returns an error.** Jarvis says "Sorry, I can't reach my brain right now." within 20 s instead of staying silent. Test in Task 9.
3. **Nothing is said after the wake word.** After 15 s without speech the app closes the voice channel and the robot goes idle. Test in Task 9.
4. **The model rambles.** Replies are capped at 400 tokens, and saying "Jarvis" stops speech within 1 s. Tests in Tasks 7 and 9.
5. **The reply has no emotion tag, an unknown tag, markdown, or emoji.** The face is neutral; tags, markdown marks and emoji are never spoken. Test in Task 8.

---

### Task 1: Firmware repository, build variant, packet framing

**Files:**
- Create: `jarvis-firmware/` by `git clone --branch v2.6.0 https://github.com/78/xiaozhi-esp32.git jarvis-firmware`, then `git switch -c jarvis`
- Modify: `main/boards/waveshare/esp32-s3-touch-lcd-1.85c/config.json` (add variant), `main/Kconfig.projbuild`, `main/CMakeLists.txt`
- Create: `main/protocols/ble_framing.h`, `main/protocols/ble_framing.cc`
- Test: `tests/host/ble_framing_test.cc`, `tests/host/run.sh` (compiles with `clang++ -std=c++20`, no ESP-IDF)

**Interfaces:**
- Produces: Kconfig `CONFIG_JARVIS_BLE_PROTOCOL`, `CONFIG_JARVIS_GLOW_FACE` (both default n, set by the variant `esp32-s3-touch-lcd-1.85c-jarvis` together with `CONFIG_BT_ENABLED=y`, `CONFIG_BT_NIMBLE_ENABLED=y`, `CONFIG_BT_NIMBLE_ATT_PREFERRED_MTU=512`, `CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE=8192`, `CONFIG_BT_NIMBLE_MEM_ALLOC_MODE_EXTERNAL=y`).
- Produces, in `namespace jarvis`:
  ```cpp
  enum class FrameType : uint8_t { kAudio = 0, kJson = 1, kPing = 2 };
  struct Frame { FrameType type; std::vector<uint8_t> payload; };
  // Empty result if type is not kJson and the payload does not fit one packet.
  std::vector<std::vector<uint8_t>> EncodeFrames(FrameType type, const uint8_t* data, size_t len, size_t max_packet);
  class Reassembler {
  public:
      std::optional<Frame> Add(const uint8_t* packet, size_t len);  // nullopt while fragments are pending
      void Reset();
  };
  constexpr size_t kMaxJsonBytes = 16 * 1024;
  ```

- [ ] **Step 1: Create the repo and branch; add the variant, the two Kconfig options, and conditional sources** (`protocols/ble_framing.cc` and later files under `if (CONFIG_JARVIS_BLE_PROTOCOL)`).
- [ ] **Step 2: Write the failing host tests**

```cpp
// audio that fits: one packet, header 0x00
auto a = EncodeFrames(FrameType::kAudio, buf150, 150, 509); assert(a.size() == 1 && a[0][0] == 0x00 && a[0].size() == 151);
// audio that does not fit: nothing
assert(EncodeFrames(FrameType::kAudio, buf600, 600, 509).empty());
// JSON of 1200 bytes at max_packet 509: three packets, headers 0x81 0x81 0x01
auto j = EncodeFrames(FrameType::kJson, json1200, 1200, 509); assert(j.size() == 3 && j[0][0] == 0x81 && j[2][0] == 0x01);
// round trip
Reassembler r; assert(!r.Add(j[0].data(), j[0].size())); assert(!r.Add(j[1].data(), j[1].size()));
auto f = r.Add(j[2].data(), j[2].size()); assert(f && f->type == FrameType::kJson && f->payload.size() == 1200);
// ping: one byte 0x02
assert(EncodeFrames(FrameType::kPing, nullptr, 0, 509)[0] == std::vector<uint8_t>{0x02});
// oversized JSON is dropped and the reassembler recovers
// empty packet and unknown type 3 return nullopt
```

- [ ] **Step 3: Run `tests/host/run.sh`; expect a compile failure.**
- [ ] **Step 4: Implement `ble_framing.cc`.**
- [ ] **Step 5: Run `tests/host/run.sh`; expect `ok`. Run the firmware build command; expect exit 0 and `CONFIG_JARVIS_BLE_PROTOCOL=y` in `sdkconfig`.**
- [ ] **Step 6: Commit** (`feat: jarvis build variant and BLE packet framing`).

### Task 2: Bluetooth voice link on the robot

**Files:**
- Create: `main/protocols/ble_protocol.h`, `main/protocols/ble_protocol.cc`, `main/protocols/jarvis_link_state.h`, `main/protocols/jarvis_link_state.cc`
- Modify: `main/application.cc` (protocol choice and start-up check, both under `#if CONFIG_JARVIS_BLE_PROTOCOL`)
- Reference: `spike-ble-voice/firmware/main/protocols/ble_protocol.cc`, `main/protocols/websocket_protocol.cc`

**Interfaces:**
- Consumes: Task 1 framing.
- Produces: `class BleProtocol : public Protocol` (GATT layout and name from Global Constraints).
- Produces, for the face (thread-safe, plain functions):
  ```cpp
  namespace jarvis { bool LinkConnected(); bool Thinking(); }
  ```
- Behaviour beyond the spike:
  - In this variant `Application::ActivationTask` skips `CheckNewVersion()`; the robot no longer needs the Mac bridge to start. Wi-Fi still connects as before.
  - Incoming `{"type":"goodbye"}` closes the voice channel (robot goes idle).
  - Incoming `{"type":"jarvis","state":"thinking"}` sets `Thinking()`; it is cleared by `tts` `start`, channel close, and disconnect.
  - While a phone is connected and the robot has sent nothing for 2 s, it sends one ping packet. Sent from a task or the `ProcessPending` hook.
  - Hello from the robot carries `"transport":"ble"`; the phone's hello sets the playback sample rate (expect 24000).
  - A dropped voice frame is counted and logged every 50 frames, never treated as a link error. NimBLE log level is set to warning.
  - Disconnect during an open channel closes it and restarts advertising.

- [ ] **Step 1: Implement `BleProtocol` and the link state; wire it in `application.cc`.**
- [ ] **Step 2: Build and flash (all files on first flash of the variant).**
- [ ] **Step 3: Verify on hardware with the spike's Mac client**

Run: `cd spike-ble-voice/mac-client && uv run --with bleak python -u echo_client.py --rounds 3`, trigger with `say Jarvis`, then `say` a sentence.
Expected: three rounds, each "heard N voice packets … about N expected", robot log shows `0 dropped`, and the robot starts with the Mac bridge stopped.

- [ ] **Step 4: Verify goodbye and thinking** with a ten-line addition to a copy of the client in `tools/ble_probe.py`: after round 1 send the thinking message (robot log prints thinking on), then goodbye (robot log shows `-> idle`).
- [ ] **Step 5: Commit** (`feat: Bluetooth LE voice protocol`).

### Task 3: Glow face on the robot

**Files:**
- Create: `main/display/glow_face_display.h`, `main/display/glow_face_display.cc`
- Modify: `main/boards/waveshare/esp32-s3-touch-lcd-1.85c/esp32-s3-touch-lcd-1.85c.cc` (construct it under `#if CONFIG_JARVIS_GLOW_FACE`), `main/audio/audio_codec.h`/`.cc` (output level)
- Reference: `spike-ble-voice/firmware/main/display/glow_face_display.cc` (geometry and emotion table), mockup `.superpowers/brainstorm/66860-1796978250/content/face-styles.html`

**Interfaces:**
- Consumes: `jarvis::Thinking()`, device state from `Application::GetInstance().GetDeviceState()`.
- Produces: `class GlowFaceDisplay : public SpiLcdDisplay` overriding `SetupUI()` and `SetEmotion(const char*)`.
- Produces: `uint8_t AudioCodec::output_level() const`: peak of the most recent output buffer, 0–255, decaying to 0 within 200 ms of silence.
- Fixed by the spec: colours `#4de8ff` on `#05080f`; twelve emotions (neutral, happy, laughing, sad, angry, surprised, curious, confused, scared, sleepy, wink, love) with the mockup's parameters; XiaoZhi emotion names map onto them as in the spike table, unknown names to neutral; states idle, connecting (spinning arc), listening (rim ring), thinking (three dots circling the rim, eyes up), speaking (mouth opening follows `output_level()`); blinking every 2–5.5 s; the stock UI shows through in every other device state.
- The face logs `face updates: X per second (state N)` every 5 s.

- [ ] **Step 1: Add `output_level()` and implement the face.** How it is drawn is the builder's choice; the spike's full-ring redraw every frame is known to be too slow.
- [ ] **Step 2: Build, flash, and run three echo rounds plus thinking with `tools/ble_probe.py`.**
- [ ] **Step 3: Verify smoothness from the serial log** (`spike-ble-voice/mac-client/serial_log.py`).

Expected: every `face updates` line during idle, listening, thinking and speaking reads 20.0 or more. If not, change the drawing technique and repeat.

- [ ] **Step 4: Ask the owner to look at it:** all five states and at least four emotions, and that the mouth follows the voice.
- [ ] **Step 5: Commit** (`feat: Glow face display`).

### Task 4: App scaffold and robot link

**Files:**
- Create: `jarvis-app/` by `flutter create --platforms=ios --org app.jarvisdesk --project-name jarvis jarvis-app`, `git init`
- Create: `lib/link/frame_codec.dart`, `lib/link/robot_link.dart`, `lib/link/ble_robot_link.dart`, `test/support/fake_robot_link.dart`
- Modify: `ios/Runner/Info.plist` (`NSBluetoothAlwaysUsageDescription`, `UIBackgroundModes` = `bluetooth-central`)
- Test: `test/link/frame_codec_test.dart`
- Reference: `spike-ble-voice/phone_app/lib/main.dart`

**Interfaces:**
- Produces:
  ```dart
  enum FrameType { audio, json, ping }
  class Frame { final FrameType type; final Uint8List payload; }
  class FrameCodec {
    FrameCodec({required int maxPacket});
    List<Uint8List> encode(FrameType type, Uint8List payload); // ArgumentError if audio does not fit
    Frame? addPacket(Uint8List packet);                         // null while fragments are pending
  }
  abstract class RobotLink {
    Stream<bool> get connected;
    Stream<Uint8List> get audioIn;                 // Opus frames from the robot
    Stream<Map<String, dynamic>> get messages;     // pings are swallowed
    Future<void> sendJson(Map<String, dynamic> message);
    Future<void> sendAudio(Uint8List opusFrame);
  }
  class BleRobotLink implements RobotLink { Future<void> start(); }  // scans, connects, reconnects forever
  class FakeRobotLink implements RobotLink { /* records sent items; test drives incoming */ }
  ```

- [ ] **Step 1: Scaffold the app, add `flutter_blue_plus`, set the plist keys.**
- [ ] **Step 2: Write failing tests** mirroring Task 1 Step 2 exactly (same sizes and header bytes), plus: an unreadable JSON payload yields no message and no exception.
- [ ] **Step 3: Run `flutter test test/link`; expect failures.**
- [ ] **Step 4: Implement `FrameCodec`, `BleRobotLink`, `FakeRobotLink`.** `BleRobotLink` connects with `License.nonprofit`, `mtu: null`, takes the packet size from the negotiated MTU minus 4, and rescans 1 s after a disconnect.
- [ ] **Step 5: Run `flutter test`; expect all pass. `flutter analyze`; expect no issues.**
- [ ] **Step 6: Commit** (`feat: app scaffold and robot link`).

### Task 5: Voice codec and end-of-speech detection

**Files:**
- Create: `lib/audio/voice_codec.dart`, `lib/audio/opus_voice_codec.dart`, `lib/audio/end_of_speech.dart`
- Test: `test/audio/end_of_speech_test.dart`, `integration_test/opus_roundtrip_test.dart`

**Interfaces:**
- Produces:
  ```dart
  abstract class VoiceCodec {
    Int16List decode(Uint8List opusFrame);   // 16 kHz mono, 960 samples
    Uint8List encode(Int16List pcm);         // 24 kHz mono, exactly 1440 samples, target 32 kbit/s
  }
  enum SpeechEvent { none, ended, noSpeech }
  class EndOfSpeechDetector {
    EndOfSpeechDetector({int silenceMs = 800, int minSpeechMs = 300, int maxMs = 20000, int noSpeechMs = 15000});
    SpeechEvent add(Int16List pcm16k);       // call once per decoded frame
    void reset();
    static const int speechRms = 600;        // tuned on hardware in Task 9
  }
  ```
- Opus library: builder's choice (`opus_dart` with `opus_flutter` is the expected one). An encoded frame must stay under 400 bytes.

- [ ] **Step 1: Write failing detector tests** with synthetic frames (loud = sine at amplitude 4000, quiet = zeros, 60 ms each):
  - 10 loud then 14 quiet frames → `ended` on the 14th quiet frame (840 ms), `none` before.
  - 3 loud (180 ms, under `minSpeechMs`) then quiet → never `ended`; `noSpeech` at 15 s.
  - only quiet → `noSpeech` at 15 s exactly once.
  - continuous loud → `ended` at 20 s.
  - `reset()` starts over.
- [ ] **Step 2: Run; expect failures. Implement the detector. Run; expect pass.**
- [ ] **Step 3: Implement `OpusVoiceCodec` and the on-device round-trip test:** a 440 Hz tone at 24 kHz encoded then decoded by a 24 kHz decoder keeps its length and has RMS within 20 % of the input; each encoded frame is under 400 bytes.
- [ ] **Step 4: Run `flutter test` and `flutter test integration_test -d <iPhone>`; expect pass.**
- [ ] **Step 5: Commit** (`feat: Opus voice codec and end-of-speech detection`).

### Task 6: Speech seam and the locked-phone gate

**Files:**
- Create: `lib/speech/speech.dart` (interfaces), `lib/speech/apple_speech.dart` (method/event channel client), `ios/Runner/AppleSpeechPlugin.swift`, `lib/probe/speech_probe_page.dart` (temporary start page), `test/support/fake_speech.dart`
- Modify: `ios/Runner/Info.plist` (`NSSpeechRecognitionUsageDescription`), `ios/Runner/AppDelegate.swift`

**Interfaces:**
- Consumes: `RobotLink`, `VoiceCodec`, `EndOfSpeechDetector`.
- Produces:
  ```dart
  abstract class SpeechToText {
    Future<void> start();                 // English, on-device only
    void addPcm(Int16List pcm16k);
    Future<String> finish();              // final transcript, '' if nothing was understood
    Future<void> cancel();
  }
  enum VoiceQuality { premium, enhanced, compact }
  abstract class TextToSpeech {
    Future<VoiceQuality> voiceQuality();  // best installed en voice: premium, else enhanced, else compact
    Stream<Int16List> speak(String text); // 24 kHz mono PCM, ends when the sentence is done
    Future<void> stop();
  }
  ```
- iOS side: `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true` fed by `SFSpeechAudioBufferRecognitionRequest`; `AVSpeechSynthesizer.write(_:toBufferCallback:)` converted to 24 kHz mono Int16. No `AVAudioSession` playback: no sound leaves the phone.
- This Swift file is the iPhone-only seam; nothing else in `lib/` may import platform channels.

- [ ] **Step 1: Implement the plugin, the Dart client and the fakes.**
- [ ] **Step 2: Build the probe page:** on robot hello it answers hello (24000 Hz, 60 ms); on `listen` `start` it recognizes until `EndOfSpeechDetector` says `ended`, then speaks back "You said: <transcript>" through the robot (`tts` `start`, paced Opus frames, `tts` `stop`), and logs for every round: foreground or locked, transcript, ms from end of speech to transcript, ms to first speech frame, voice quality.
- [ ] **Step 3: Run on the iPhone with the app in front.** Expected: three rounds with correct transcripts and audible speech from the robot.
- [ ] **Step 4: GATE. Run ten rounds with the phone locked,** including one where the probe waits 30 s before speaking and one sentence of 40 words.

Expected: ten of ten rounds complete while locked. **If any locked round fails, stop.** Record which part failed (recognition, synthesis, or the app being paused) and bring it to the owner with the spec's two fallbacks (on-device speech model in the app, provider speech service). Do not continue to Task 7 without his decision.

- [ ] **Step 5: Commit** (`feat: Apple speech seam and locked-phone probe`).

### Task 7: Model connection and tool loop

**Files:**
- Create: `lib/brain/chat_model.dart`, `lib/brain/openai_style_model.dart`, `lib/brain/agent.dart`, `test/support/fake_chat_model.dart`
- Test: `test/brain/openai_style_model_test.dart`, `test/brain/agent_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class ChatMessage { final String role; final String content; final List<ToolCall> toolCalls; final String? toolCallId; }
  class ToolCall { final String id; final String name; final String argumentsJson; }
  class ToolSpec { final String name; final String description; final Map<String, dynamic> parameters; }
  sealed class ModelEvent {}   // TextDelta(String text) | ToolCallRequested(ToolCall call) | ModelDone()
  abstract class ChatModel {
    Stream<ModelEvent> send(List<ChatMessage> messages, {List<ToolSpec> tools = const [], int maxTokens = 400});
  }
  class OpenAiStyleModel implements ChatModel {
    OpenAiStyleModel({required Uri baseUrl, String? apiKey, required String model, http.Client? client});
  }
  abstract class Tool { ToolSpec get spec; Future<String> run(Map<String, dynamic> arguments); }
  class Agent {
    Agent({required ChatModel model, required String systemPrompt, List<Tool> tools = const []});
    Stream<String> reply(String userText);  // text deltas of the final answer
    void cancel();                           // ends the current reply stream at once
    void reset();                            // forget the conversation
  }
  class ModelUnreachable implements Exception {}
  ```
- `OpenAiStyleModel` posts to `<baseUrl>/v1/chat/completions` with `stream: true`, reads server-sent events, ignores reasoning deltas (`reasoning`, `reasoning_content`), and throws `ModelUnreachable` on connection failure, HTTP status 400 or above, or 20 s without a first byte.
- `Agent` keeps at most the last 20 messages, runs tool calls for at most 5 rounds, and reports an unknown tool back to the model as an error result.

- [ ] **Step 1: Write failing tests**
  - canned SSE with three content deltas, a reasoning delta and `[DONE]` → `TextDelta` ×3 then `ModelDone`; the reasoning text never appears.
  - SSE lines split across network chunks parse the same.
  - canned tool-call stream (arguments split over deltas) → one `ToolCallRequested` with joined arguments.
  - HTTP 500 and a refused connection → `ModelUnreachable`.
  - the request body carries `max_tokens: 400`, the model name, and the tools when given.
  - `Agent` with a fake model asking for tool `echo` then answering → `reply` yields only the final answer; the second request contains the tool result.
  - `Agent` with a model that asks for tools forever stops after 5 rounds.
  - `cancel()` mid-stream closes `reply` and the next `reply` works.
  - after 12 exchanges the request holds the system prompt plus 20 messages.
- [ ] **Step 2: Run; expect failures. Implement. Run; expect pass.**
- [ ] **Step 3: Check against the real server:** a `dart run tool/ask.dart "What is the capital of France?"` script prints a streamed answer from `http://192.168.0.26:1234`, model `openai/gpt-oss-20b`.
- [ ] **Step 4: Commit** (`feat: OpenAI-style model connection and tool loop`).

### Task 8: Reply shaping

**Files:**
- Create: `lib/brain/reply_shaping.dart`, `lib/brain/prompt.dart`
- Test: `test/brain/reply_shaping_test.dart`

**Interfaces:**
- Produces:
  ```dart
  const emotions = ['neutral','happy','laughing','sad','angry','surprised','curious','confused','scared','sleepy','wink','love'];
  // XiaoZhi names the robot understands for each of ours:
  const robotEmotion = {'curious':'thinking','wink':'winking','love':'loving','scared':'shocked'}; // others pass through
  class ReplyShaper {
    String? emotion;                    // set once the tag is known; 'neutral' if absent or unknown
    List<String> add(String delta);     // complete speakable sentences, in order
    List<String> finish();              // whatever is left
  }
  const systemPrompt = '...';
  ```
- The model is told to start every reply with one tag such as `[happy]`, then answer in one to three short spoken sentences, plain words, no lists, no markdown, no emoji.
- `ReplyShaper` removes the leading tag, markdown marks (`*`, `_`, `#`, backticks, link syntax keeping the link text) and emoji; splits at `.`, `!`, `?` followed by space or end; does not split inside numbers ("3.5") or after single-letter abbreviations; merges sentences shorter than 12 characters into the next one.

- [ ] **Step 1: Write failing tests**
  - `"[happy] Paris is the capital. It is in France."` fed one character at a time → emotion `happy`, sentences `["Paris is the capital.", "It is in France."]`.
  - no tag → `neutral`, text intact. `"[grumpy] No."` → `neutral`, `["No."]`.
  - tag split across deltas (`"[hap"`, `"py] Hi."`) → `happy`.
  - `"Pi is 3.14 roughly. Yes."` → two sentences, the first containing `3.14`.
  - `"**Bold** and `code` 😀 done."` → `["Bold and code done."]`.
  - `"See [the docs](http://x.y) now."` → `["See the docs now."]`.
  - text without final punctuation comes out of `finish()`.
  - a reply that is only a tag yields no sentences.
- [ ] **Step 2: Run; expect failures. Implement. Run; expect pass.**
- [ ] **Step 3: Commit** (`feat: reply shaping and system prompt`).

### Task 9: The conversation

**Files:**
- Create: `lib/conversation/conversation.dart`, `lib/conversation/speech_sender.dart`
- Test: `test/conversation/conversation_test.dart`, `test/conversation/speech_sender_test.dart`

**Interfaces:**
- Consumes: `RobotLink`, `VoiceCodec`, `EndOfSpeechDetector`, `SpeechToText`, `TextToSpeech`, `Agent`, `ReplyShaper`, `robotEmotion`.
- Produces:
  ```dart
  enum ConversationState { disconnected, idle, listening, thinking, speaking }
  class Exchange { final String heard; final String said; final String emotion; }
  class Conversation {
    Conversation({required RobotLink link, required VoiceCodec codec, required SpeechToText stt,
                  required TextToSpeech tts, required Agent agent, DateTime Function() now = DateTime.now});
    void start();
    ValueListenable<ConversationState> get state;
    Stream<Exchange> get exchanges;
  }
  class SpeechSender {   // turns PCM into paced Opus frames
    SpeechSender({required RobotLink link, required VoiceCodec codec, DateTime Function() now = DateTime.now});
    Future<void> send(Stream<Int16List> pcm24k);  // completes when the last frame has been sent
    void stop();
  }
  ```
- Message flow per turn (phone side):
  1. Robot `hello` → reply `{"type":"hello","transport":"ble","session_id":<new id>,"audio_params":{"format":"opus","sample_rate":24000,"channels":1,"frame_duration":60}}`.
  2. Robot `listen` `start` → `stt.start()`, detector reset, decoded frames go to both.
  3. Detector `ended` → `stt.finish()`. Empty transcript → keep listening (back to 2). Otherwise send `{"type":"stt","text":…}` and `{"type":"jarvis","state":"thinking"}`.
  4. `agent.reply(text)` through `ReplyShaper`. When the emotion is known send `{"type":"llm","emotion":<robot name>}`. Before the first sentence send `{"type":"tts","state":"start"}`; each sentence: `{"type":"tts","state":"sentence_start","text":…}` then its speech through `SpeechSender`; at the end `{"type":"tts","state":"stop"}`. The robot then starts listening again by itself.
  5. Detector `noSpeech` → send `{"type":"goodbye"}`, state idle.
  6. Robot `abort` → `agent.cancel()`, `tts.stop()`, `SpeechSender.stop()`, send `tts` `stop`.
  7. `ModelUnreachable`, or no first sentence 20 s after step 3 → speak exactly "Sorry, I can't reach my brain right now." as a normal answer with emotion `sad`.
  8. Link drops → cancel everything, state disconnected; on reconnect state idle. `agent.reset()` after 10 minutes without a turn.
- `SpeechSender` cuts PCM into 1440-sample frames (last one zero-padded), sends frame *n* no earlier than `start + n×60 ms − 300 ms`.

- [ ] **Step 1: Write failing tests** with `FakeRobotLink`, fake speech, fake model and an injected clock:
  - happy path: hello, listen start, loud then quiet frames, transcript "what time is it", model says `"[happy] It is noon. Have a nice day."` → the link received, in order: hello reply, stt, jarvis thinking, llm happy, tts start, sentence_start "It is noon.", audio frames, sentence_start "Have a nice day.", audio frames, tts stop; one `Exchange` emitted; states went listening → thinking → speaking → listening.
  - empty transcript → no stt message, still listening.
  - 15 s of quiet → goodbye sent, state idle (Review Focus 3).
  - model throws `ModelUnreachable` → the apology sentence is spoken with `llm` emotion `sad` (Review Focus 2).
  - model never answers → apology after 20 s of injected time (Review Focus 2).
  - `abort` during speaking → no audio frame is sent after it, `tts stop` follows, agent cancelled (Review Focus 4).
  - link drops during speaking → state disconnected, no exception, and a later hello starts a clean turn (Review Focus 1).
  - `SpeechSender`: 3 s of PCM → 50 frames; with the injected clock no frame is sent more than 300 ms early; `stop()` halts within one frame.
  - emotion `curious` is sent to the robot as `thinking`.
- [ ] **Step 2: Run; expect failures. Implement. Run `flutter test`; expect all pass.**
- [ ] **Step 3: Commit** (`feat: conversation loop`).

### Task 10: App shell, settings, and acceptance on hardware

**Files:**
- Create: `lib/main.dart` (replace), `lib/app/home_page.dart`, `lib/app/settings_page.dart`, `lib/app/settings_store.dart`
- Modify: `ios/Runner/Info.plist` (`NSLocalNetworkUsageDescription`, `NSAppTransportSecurity` → `NSAllowsLocalNetworking`), delete `lib/probe/`
- Test: `test/app/settings_store_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class BrainSettings { final Uri baseUrl; final String model; final String? apiKey; }
  class SettingsStore {
    Future<BrainSettings> load();   // defaults: http://192.168.0.26:1234, openai/gpt-oss-20b, no key
    Future<void> save(BrainSettings settings);  // address and model in preferences, key in the Keychain only
  }
  ```
- Home page (dark, `#05080f` with `#4de8ff` accents): robot connection state, conversation state, the last exchange as text, a warning banner "Download a Premium English voice in iOS Settings" whenever `voiceQuality()` is `compact`, a gear to settings. Settings page: address, model, key (obscured), and a volume slider 0–100 that sends the robot `self.audio_speaker.set_volume` as an `mcp` message. Saving settings rebuilds the `Agent`.

- [ ] **Step 1: Write failing store tests** (defaults; round trip; the key never appears in preferences) with fake storage. Implement the store and pages. `flutter test`, `flutter analyze` clean.
- [ ] **Step 2: Install on the iPhone** (`flutter build ios --release`, `xcrun devicectl device install app`).
- [ ] **Step 3: Acceptance with the owner, phone locked for all of it:**
  - five questions in a row, each answered aloud, face showing listening, thinking, speaking;
  - a follow-up without the wake word within a few seconds of an answer;
  - "Jarvis" during a long answer stops it within 1 s;
  - silence after the wake word → robot idle after about 15 s;
  - LM Studio stopped → the spoken apology;
  - phone carried out of range mid-answer and back → robot idle within 5 s, next question works without opening the app (Review Focus 1);
  - serial log: every `face updates` line 20.0 or more;
  - tune `EndOfSpeechDetector.speechRms` if Jarvis cuts the owner off or waits too long.
- [ ] **Step 4: Record measured delays** (end of speech → first sound) in `jarvis-app/README.md` with how to build, install and run both parts.
- [ ] **Step 5: Commit both repos** (`feat: app shell, settings, step 1 acceptance`).
