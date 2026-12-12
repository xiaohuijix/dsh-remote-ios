import SwiftUI

@main
struct DSHRemoteApp: App {
    @StateObject private var appModel = AAAppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(nil)
                .environment(\.font, .custom("Anthropic Serif Web Text", size: 17))
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var appModel: AAAppModel

    var body: some View {
        if appModel.loggedIn {
            AADeviceListView()
        } else {
            AALoginView()
        }
    }
}
