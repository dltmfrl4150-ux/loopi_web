import SwiftUI

/// STEP-1 remote pad only. Playback state is intentionally not shown.
struct ContentView: View {
  @EnvironmentObject private var session: WatchSessionClient

  var body: some View {
    ScrollView {
      VStack(spacing: 10) {
        Text("Loopi")
          .font(.headline)

        connectionBanner

        Button("Play / Pause") {
          session.sendTogglePlayPause()
        }
        .buttonStyle(.borderedProminent)

        HStack(spacing: 8) {
          Button("Prev") {
            session.sendPreviousSection()
          }
          .buttonStyle(.bordered)

          Button("Next") {
            session.sendNextSection()
          }
          .buttonStyle(.bordered)
        }

        Button("Restart section") {
          session.sendReloopSection()
        }
        .buttonStyle(.bordered)

        statusLine
      }
      .padding(.horizontal, 8)
    }
  }

  private var connectionBanner: some View {
    Text(connectionLabel)
      .font(.caption2)
      .foregroundStyle(session.isReachable ? .green : .secondary)
      .multilineTextAlignment(.center)
  }

  private var connectionLabel: String {
    if !session.isActivated {
      return "Session: activating…"
    }
    if session.isReachable {
      return "iPhone: reachable"
    }
    return "iPhone: not reachable"
  }

  private var statusLine: some View {
    VStack(spacing: 2) {
      if let command = session.lastCommand {
        Text("Last: \(command)")
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Text(statusText)
        .font(.caption2)
        .foregroundStyle(statusColor)
        .multilineTextAlignment(.center)
    }
    .padding(.top, 4)
  }

  private var statusText: String {
    switch session.lastStatus {
    case .idle:
      return "Ready"
    case .sending:
      return "Sending…"
    case .sent:
      return "Sent"
    case .failed(let reason):
      return "Failed: \(reason)"
    }
  }

  private var statusColor: Color {
    switch session.lastStatus {
    case .idle, .sending:
      return .secondary
    case .sent:
      return .green
    case .failed:
      return .red
    }
  }
}

#if DEBUG
struct ContentView_Previews: PreviewProvider {
  static var previews: some View {
    ContentView()
      .environmentObject(WatchSessionClient.shared)
  }
}
#endif
