# Jarvis app

The phone side of **Jarvis**, a small desk robot with a round face, a microphone and a
speaker (a Waveshare ESP32-S3-Touch-LCD-1.85C). The robot hears the wake word and shows
the face; this app is its brain. It runs on an iPhone, talks to the robot over Bluetooth
LE, and keeps working with the phone locked.

The robot's firmware is in the companion repository
[jarvis-firmware](https://github.com/Auto-Black-Salt/jarvis-firmware).

## What it does

- **Hears:** the robot streams its microphone to the phone; Apple's speech recognition
  turns it into text, on the phone itself when the language allows it.
- **Thinks:** the question goes to a language model with an OpenAI-style API. The address,
  model name and key are set in the app; a model on your own network works. The key is
  kept in the iOS Keychain.
- **Speaks:** the answer is spoken with an Apple voice and streamed to the robot's
  speaker, sentence by sentence, while the robot's face shows the matching emotion.
- **Remembers:** the chat is kept until you start a new conversation. Ended conversations
  are put away, not deleted. Long conversations are condensed into short notes that go
  along with every question; the notes are mirrored to your iCloud.
- **Pairs:** the app belongs to one robot, by scanning the QR code on the robot's screen.
  Each time they connect, both sides prove that they know the shared key.
- **Languages:** English and Hungarian.

Voice and text between phone and robot are not encrypted.

## Layout

| Folder | What is in it |
| --- | --- |
| `lib/link` | Bluetooth link to the robot, message framing, pairing |
| `lib/audio` | Opus voice codec, end-of-speech detection |
| `lib/speech` | Speech recognition and voices (Swift side in `ios/Runner`) |
| `lib/brain` | Model connection, tool loop, prompts, long-term memory |
| `lib/conversation` | The listen, think, speak loop |
| `lib/app` | Screens, settings, storage |
| `tool` | Command-line checks against a model server |
| `docs` | The design and the first build plan |

## Build and run

You need Flutter (3.44 or newer), Xcode and an Apple developer team.

```sh
flutter pub get
flutter test
flutter build ios --release
```

Set your own team and bundle identifier in `ios/Runner.xcodeproj` before building; the
iCloud notes need the iCloud key-value capability on that identifier. Install the build
on the phone from Xcode or with `xcrun devicectl device install app`.

On first start: allow Bluetooth, speech recognition and the camera, scan the code on the
robot, then set the model's address under Settings. The default address is a private
network address and will not exist on your network.

To check a model server without the phone:

```sh
dart run tool/ask.dart --url http://your-server:1234 --model your/model "What is the capital of France?"
```

## Status

A personal project in progress. Android is not set up yet. No licence has been chosen
for this code yet.
