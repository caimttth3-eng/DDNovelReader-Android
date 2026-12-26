import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var shareChannel: FlutterMethodChannel?
  private var pendingSharedPaths: [String] = []

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    handleIncomingFile(url)
    _ = super.application(app, open: url, options: options)
    return true
  }

  func handleIncomingFile(_ url: URL) {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    do {
      let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      let inbox = docs.appendingPathComponent("shared_inbox", isDirectory: true)
      if !FileManager.default.fileExists(atPath: inbox.path) {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
      }
      let ts = Int(Date().timeIntervalSince1970 * 1000)
      let dst = inbox.appendingPathComponent("\(ts)_\(url.lastPathComponent)")
      if FileManager.default.fileExists(atPath: dst.path) {
        try FileManager.default.removeItem(at: dst)
      }
      try FileManager.default.copyItem(at: url, to: dst)
      pendingSharedPaths.append(dst.path)
      DispatchQueue.main.async { [weak self] in
        self?.shareChannel?.invokeMethod("onShared", arguments: nil)
      }
    } catch {
      // 拷贝失败时忽略，避免影响打开应用
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SystemSpeechPlugin") {
      SystemSpeechPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ShareIntentChannel") {
      let channel = FlutterMethodChannel(
        name: "com.ddnovelreader/share_intent",
        binaryMessenger: registrar.messenger()
      )
      shareChannel = channel
      channel.setMethodCallHandler { [weak self] call, result in
        if call.method == "getSharedFiles" {
          let paths = self?.pendingSharedPaths ?? []
          self?.pendingSharedPaths = []
          result(paths)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}