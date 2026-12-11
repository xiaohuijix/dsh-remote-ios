import SwiftUI

@main
struct DSHRemoteApp: App {
    @StateObject private var appModel = AAAppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .preferredColorScheme(nil)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var appModel: AAAppModel

    var body: some View {
        if appModel.loggedIn {
            AASessionListView()
        } else {
            AALoginView()
        }
    }
}
