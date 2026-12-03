import Flutter
import UIKit
import WatchConnectivity

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var playerRemoteWatchBridge: PlayerRemoteWatchBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Apple Watch → existing Flutter remote bus (com.loopi.player_remote).
    // Bridge lives in this file so Runner compiles without a pbxproj edit on Windows.
    let bridge = PlayerRemoteWatchBridge(
      messenger: engineBridge.applicationRegistrar.messenger()
    )
    bridge.start()
    playerRemoteWatchBridge = bridge
  }
}

/// Forwards Apple Watch playback commands into the existing Flutter
/// MethodChannel (`com.loopi.player_remote` / `command`).
///
/// Realtime control only: failed sends are never queued for later delivery.
final class PlayerRemoteWatchBridge: NSObject, WCSessionDelegate {
  static let channelName = "com.loopi.player_remote"
  static let methodName = "command"
  static let messageKey = "command"

  /// Must stay aligned with `PlayerRemoteControl.parseCommand` in Dart.
  private static let allowedCommands: Set<String> = [
    "play",
    "pause",
    "toggle",
    "toggle_play_pause",
    "play_pause",
    "reloop",
    "reloop_section",
    "restart_section",
    "next",
    "next_section",
    "prev",
    "previous",
    "previous_section",
  ]

  private let channel: FlutterMethodChannel
  private let dedupeInterval: TimeInterval = 0.25
  private var lastCommand: String?
  private var lastCommandAt: Date = .distantPast

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: PlayerRemoteWatchBridge.channelName,
      binaryMessenger: messenger
    )
    super.init()
  }

  func start() {
    guard WCSession.isSupported() else {
      NSLog("[LOOPI] PlayerRemoteWatchBridge WCSession unsupported")
      return
    }
    let session = WCSession.default
    session.delegate = self
    session.activate()
    NSLog("[LOOPI] PlayerRemoteWatchBridge activating WCSession")
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      NSLog("[LOOPI] PlayerRemoteWatchBridge activation error: \(error.localizedDescription)")
      return
    }
    NSLog("[LOOPI] PlayerRemoteWatchBridge activation state=\(activationState.rawValue)")
  }

  func sessionDidBecomeInactive(_ session: WCSession) {
    NSLog("[LOOPI] PlayerRemoteWatchBridge sessionDidBecomeInactive")
  }

  func sessionDidDeactivate(_ session: WCSession) {
    NSLog("[LOOPI] PlayerRemoteWatchBridge sessionDidDeactivate — reactivating")
    session.activate()
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    NSLog(
      "[LOOPI] PlayerRemoteWatchBridge watchState paired=\(session.isPaired) installed=\(session.isWatchAppInstalled)"
    )
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any]
  ) {
    handleIncoming(message: message, replyHandler: nil)
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    handleIncoming(message: message, replyHandler: replyHandler)
  }

  // MARK: - Forwarding

  private func handleIncoming(
    message: [String: Any],
    replyHandler: (([String: Any]) -> Void)?
  ) {
    let raw = extractCommand(from: message)
    guard let command = normalize(raw), Self.allowedCommands.contains(command) else {
      NSLog("[LOOPI] PlayerRemoteWatchBridge reject payload: \(String(describing: raw))")
      replyHandler?(["ok": false, "error": "invalid_command"])
      return
    }

    if shouldDropDuplicate(command) {
      NSLog("[LOOPI] PlayerRemoteWatchBridge drop duplicate \(command)")
      replyHandler?(["ok": false, "error": "duplicate"])
      return
    }

    DispatchQueue.main.async { [weak self] in
      self?.invokeFlutter(command: command, replyHandler: replyHandler)
    }
  }

  private func extractCommand(from message: [String: Any]) -> String? {
    if let value = message[Self.messageKey] as? String {
      return value
    }
    if let value = message[Self.messageKey] {
      return String(describing: value)
    }
    return nil
  }

  private func normalize(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed.isEmpty ? nil : trimmed
  }

  private func shouldDropDuplicate(_ command: String) -> Bool {
    let now = Date()
    if lastCommand == command, now.timeIntervalSince(lastCommandAt) < dedupeInterval {
      return true
    }
    lastCommand = command
    lastCommandAt = now
    return false
  }

  private func invokeFlutter(
    command: String,
    replyHandler: (([String: Any]) -> Void)?
  ) {
    channel.invokeMethod(Self.methodName, arguments: command) { result in
      if let error = result as? FlutterError {
        NSLog(
          "[LOOPI] PlayerRemoteWatchBridge Flutter error \(error.code): \(error.message ?? "")"
        )
        replyHandler?(["ok": false, "error": error.code])
        return
      }
      if result is NSNull || result == nil {
        NSLog("[LOOPI] PlayerRemoteWatchBridge no Flutter result for \(command)")
        replyHandler?(["ok": false, "error": "no_handler"])
        return
      }
      let ok = (result as? Bool) ?? false
      if !ok {
        NSLog("[LOOPI] PlayerRemoteWatchBridge Flutter rejected \(command) (practice inactive?)")
      }
      replyHandler?(["ok": ok])
    }
  }
}
