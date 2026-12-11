import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppleSpeechPlugin") {
      AppleSpeechPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JarvisCloudNotes") {
      registerCloudNotes(registrar.messenger())
    }
  }

  /// The long-term notes, mirrored into the person's iCloud key-value store.
  private func registerCloudNotes(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "jarvis/cloud", binaryMessenger: messenger)
    let store = NSUbiquitousKeyValueStore.default
    store.synchronize()
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "get":
        store.synchronize()
        if let notes = store.string(forKey: "notes") {
          result(["notes": notes, "at": store.string(forKey: "notesAt") ?? ""])
        } else {
          result(nil)
        }
      case "set":
        let args = call.arguments as? [String: Any]
        store.set(args?["notes"] as? String ?? "", forKey: "notes")
        store.set(args?["at"] as? String ?? "", forKey: "notesAt")
        store.synchronize()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
