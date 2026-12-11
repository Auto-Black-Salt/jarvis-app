import AVFoundation
import Flutter
import Speech

/// Apple's speech recognition and speech synthesis for the Dart side.
///
/// This file is the only iPhone-specific code of the brain. Audio comes from
/// the robot and goes to the robot: the phone's own microphone and speaker
/// are never used, and no audio session is started.
///
/// Channel "jarvis/speech".
///   Dart -> Swift: sttStart, sttAddPcm(bytes), sttFinish -> String, sttCancel,
///                  ttsVoiceQuality -> String, ttsSpeak({id, text}), ttsStop
///   Swift -> Dart: ttsAudio({id, pcm}), ttsDone({id})
/// PCM is 16-bit little-endian mono: 16 kHz into recognition, 24 kHz out of
/// synthesis.
final class AppleSpeechPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "jarvis/speech", binaryMessenger: registrar.messenger())
    let instance = AppleSpeechPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  private let channel: FlutterMethodChannel

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "sttStart":
      sttStart(result)
    case "sttAddPcm":
      if let data = call.arguments as? FlutterStandardTypedData { sttAdd(data.data) }
      result(nil)
    case "sttFinish":
      sttFinish(result)
    case "sttCancel":
      sttCancel()
      result(nil)
    case "languageSupport":
      let args = call.arguments as? [String: Any]
      result(languageSupport(args?["locale"] as? String ?? "en-US"))
    case "setLanguage":
      let args = call.arguments as? [String: Any]
      sttCancel()
      locale = args?["locale"] as? String ?? "en-US"
      allowServer = args?["allowServer"] as? Bool ?? false
      recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale))
      result(nil)
    case "ttsVoiceQuality":
      result(Self.qualityName(Self.bestVoice(locale)))
    case "ttsSpeak":
      let args = call.arguments as? [String: Any]
      ttsSpeak(id: args?["id"] as? Int ?? 0, text: args?["text"] as? String ?? "")
      result(nil)
    case "ttsStop":
      ttsStop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Speech to text

  private static let micFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

  /// The language heard and spoken, as a locale such as "en-US" or "hu-HU".
  private var locale = "en-US"
  /// Whether speech may go to Apple's servers when the phone cannot
  /// recognise the language by itself. Only true when the person agreed.
  private var allowServer = false
  private lazy var recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

  /// What this phone can do in a language: how it would recognise speech
  /// ("onDevice", "server" or "none") and how good its best voice is.
  private func languageSupport(_ locale: String) -> [String: String] {
    var recognition = "none"
    if let r = SFSpeechRecognizer(locale: Locale(identifier: locale)) {
      recognition = r.supportsOnDeviceRecognition ? "onDevice" : "server"
    }
    let prefix = String(locale.prefix(2))
    let hasVoice = AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix(prefix) }
    return [
      "recognition": recognition,
      "voice": hasVoice ? Self.qualityName(Self.bestVoice(locale)) : "none",
    ]
  }
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  /// Goes up with every utterance, so that a late answer for an old one is ignored.
  private var utterance = 0
  private var heard = ""
  private var finished = false
  private var waiting: FlutterResult?

  private func sttStart(_ result: @escaping FlutterResult) {
    let begin = { [weak self] in
      guard let self = self else { return }
      guard let recognizer = self.recognizer, recognizer.isAvailable else {
        result(FlutterError(code: "unavailable", message: "Speech recognition is not available", details: nil))
        return
      }
      let onDevice = recognizer.supportsOnDeviceRecognition
      guard onDevice || self.allowServer else {
        result(FlutterError(code: "not_on_device", message: "On-device recognition is not available", details: nil))
        return
      }
      self.sttCancel()
      self.utterance += 1
      let current = self.utterance
      self.heard = ""
      self.finished = false

      let request = SFSpeechAudioBufferRecognitionRequest()
      // On the phone itself whenever it can: then nothing is sent to Apple.
      request.requiresOnDeviceRecognition = onDevice
      request.shouldReportPartialResults = true
      if #available(iOS 16.0, *) { request.addsPunctuation = true }
      self.request = request
      self.task = recognizer.recognitionTask(with: request) { [weak self] res, error in
        DispatchQueue.main.async {
          guard let self = self, current == self.utterance else { return }
          if let res = res {
            self.heard = res.bestTranscription.formattedString
            if res.isFinal { self.sttDone() }
          }
          if error != nil { self.sttDone() }
        }
      }
      result(nil)
    }

    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
      begin()
    case .notDetermined:
      SFSpeechRecognizer.requestAuthorization { status in
        DispatchQueue.main.async {
          if status == .authorized {
            begin()
          } else {
            result(FlutterError(code: "denied", message: "Speech recognition was not allowed", details: nil))
          }
        }
      }
    default:
      result(FlutterError(code: "denied", message: "Speech recognition is not allowed in iOS Settings", details: nil))
    }
  }

  private func sttAdd(_ data: Data) {
    guard let request = request, !data.isEmpty else { return }
    let frames = AVAudioFrameCount(data.count / 2)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.micFormat, frameCapacity: frames) else { return }
    buffer.frameLength = frames
    data.withUnsafeBytes { raw in
      if let src = raw.baseAddress, let dst = buffer.int16ChannelData?[0] {
        memcpy(dst, src, Int(frames) * 2)
      }
    }
    request.append(buffer)
  }

  private func sttFinish(_ result: @escaping FlutterResult) {
    guard request != nil else {
      result(heard)
      return
    }
    if finished {
      result(takeHeard())
      return
    }
    waiting = result
    request?.endAudio()
    // The recognizer normally answers within a few hundred milliseconds. If it
    // does not, what it has understood so far is the answer.
    let current = utterance
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      guard let self = self, current == self.utterance else { return }
      self.sttDone()
    }
  }

  private func sttDone() {
    finished = true
    if let waiting = waiting {
      self.waiting = nil
      waiting(takeHeard())
    }
  }

  private func takeHeard() -> String {
    let text = heard
    task?.cancel()
    task = nil
    request = nil
    utterance += 1
    return text
  }

  private func sttCancel() {
    utterance += 1
    task?.cancel()
    task = nil
    request = nil
    heard = ""
    if let waiting = waiting {
      self.waiting = nil
      waiting("")
    }
  }

  // MARK: - Text to speech

  private static let speakerFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!

  private let synthesizer = AVSpeechSynthesizer()
  private let ttsQueue = DispatchQueue(label: "jarvis.tts")
  /// The sentence being spoken; 0 when none. Only touched on `ttsQueue`.
  private var speakingId = 0

  private static func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
    if #available(iOS 16.0, *), voice.quality == .premium { return 3 }
    return voice.quality == .enhanced ? 2 : 1
  }

  /// The best installed voice of the locale's language; among equals, the
  /// one of the locale itself (American English rather than British).
  private static func bestVoice(_ locale: String) -> AVSpeechSynthesisVoice? {
    let prefix = String(locale.prefix(2))
    let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
    return voices.max { a, b in
      let ra = rank(a) * 2 + (a.language == locale ? 1 : 0)
      let rb = rank(b) * 2 + (b.language == locale ? 1 : 0)
      return ra < rb
    } ?? AVSpeechSynthesisVoice(language: locale)
  }

  private static func qualityName(_ voice: AVSpeechSynthesisVoice?) -> String {
    guard let voice = voice else { return "compact" }
    switch rank(voice) {
    case 3: return "premium"
    case 2: return "enhanced"
    default: return "compact"
    }
  }

  private func ttsSpeak(id: Int, text: String) {
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = Self.bestVoice(locale)
    ttsQueue.async { self.speakingId = id }
    var converter: AVAudioConverter?

    synthesizer.write(utterance) { [weak self] buffer in
      guard let self = self else { return }
      self.ttsQueue.async {
        guard self.speakingId == id else { return }
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
          // An empty buffer marks the end of the sentence.
          self.speakingId = 0
          DispatchQueue.main.async { self.channel.invokeMethod("ttsDone", arguments: ["id": id]) }
          return
        }
        if converter == nil {
          converter = AVAudioConverter(from: pcm.format, to: Self.speakerFormat)
        }
        guard let conv = converter, let data = Self.convert(pcm, with: conv), !data.isEmpty else { return }
        DispatchQueue.main.async {
          self.channel.invokeMethod(
            "ttsAudio", arguments: ["id": id, "pcm": FlutterStandardTypedData(bytes: data)])
        }
      }
    }
  }

  private func ttsStop() {
    synthesizer.stopSpeaking(at: .immediate)
    ttsQueue.async {
      let id = self.speakingId
      self.speakingId = 0
      if id != 0 {
        DispatchQueue.main.async { self.channel.invokeMethod("ttsDone", arguments: ["id": id]) }
      }
    }
  }

  /// Converts one buffer from the voice's own format to 24 kHz 16-bit mono.
  private static func convert(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter) -> Data? {
    let ratio = speakerFormat.sampleRate / input.format.sampleRate
    let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 256
    guard let output = AVAudioPCMBuffer(pcmFormat: speakerFormat, frameCapacity: capacity) else { return nil }
    var given = false
    var error: NSError?
    converter.convert(to: output, error: &error) { _, status in
      if given {
        status.pointee = .noDataNow
        return nil
      }
      given = true
      status.pointee = .haveData
      return input
    }
    guard error == nil, output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return nil }
    return Data(bytes: samples, count: Int(output.frameLength) * 2)
  }
}
