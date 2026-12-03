import SwiftUI

@main
struct LoopiWatchApp: App {
  @StateObject private var session = WatchSessionClient.shared

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environmentObject(session)
        .onAppear {
          session.activate()
        }
    }
  }
}
