import SwiftUI

@main
struct DSHRemoteApp: App {
    @StateObject private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(nil)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        if appModel.isConfigured && appModel.hasSession {
            SessionListView()
        } else {
            PairingView()
        }
    }
}
