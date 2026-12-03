import Combine
import Foundation
import WatchConnectivity

/// Sends STEP-1 playback commands to the iPhone Loopi app via WCSession.
/// Does not invent or display playback state — only connection + send outcome.
final class WatchSessionClient: NSObject, ObservableObject, WCSessionDelegate {
  static let shared = WatchSessionClient()

  static let messageKey = "command"

  enum SendStatus: Equatable {
    case idle
    case sending
    case sent
    case failed(String)
  }

  @Published private(set) var isReachable = false
  @Published private(set) var isActivated = false
  @Published private(set) var lastStatus: SendStatus = .idle
  @Published private(set) var lastCommand: String?

  private override init() {
    super.init()
  }

  func activate() {
    guard WCSession.isSupported() else {
      lastStatus = .failed("WCSession unsupported")
      return
    }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  /// Canonical payloads matching Flutter `PlayerRemoteControl.parseCommand`.
  func sendTogglePlayPause() { send(command: "toggle_play_pause") }
  func sendPreviousSection() { send(command: "previous_section") }
  func sendNextSection() { send(command: "next_section") }
  func sendReloopSection() { send(command: "reloop_section") }

  private func send(command: String) {
    lastCommand = command

    guard WCSession.isSupported() else {
      lastStatus = .failed("WCSession unsupported")
      return
    }

    let session = WCSession.default
    guard session.activationState == .activated else {
      // Realtime only — do not queue for later delivery.
      lastStatus = .failed("session not activated")
      session.activate()
      return
    }

    guard session.isReachable else {
      lastStatus = .failed("iPhone not reachable")
      return
    }

    lastStatus = .sending
    let payload: [String: Any] = [Self.messageKey: command]
    session.sendMessage(
      payload,
      replyHandler: { [weak self] reply in
        DispatchQueue.main.async {
          let ok = (reply["ok"] as? Bool) ?? false
          if ok {
            self?.lastStatus = .sent
          } else {
            let error = (reply["error"] as? String) ?? "rejected"
            self?.lastStatus = .failed(error)
          }
        }
      },
      errorHandler: { [weak self] error in
        DispatchQueue.main.async {
          // No deferred retry / transferUserInfo for playback commands.
          self?.lastStatus = .failed(error.localizedDescription)
        }
      }
    )
  }

  private func refreshReachability(_ session: WCSession) {
    DispatchQueue.main.async { [weak self] in
      self?.isActivated = session.activationState == .activated
      self?.isReachable = session.isReachable
    }
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async { [weak self] in
      self?.isActivated = activationState == .activated
      self?.isReachable = session.isReachable
      if let error {
        self?.lastStatus = .failed(error.localizedDescription)
      }
    }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    refreshReachability(session)
  }

#if os(watchOS)
  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    // STEP 1: phone → watch playback sync not implemented.
  }
#endif
}
