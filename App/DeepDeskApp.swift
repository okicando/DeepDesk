import SwiftUI
import DeepDeskUI

@main
struct DeepDeskApp: App {
    var body: some Scene {
        #if os(macOS)
        Window("DeepDesk", id: "workspace") {
            WorkspaceView()
                .frame(minWidth: 860, minHeight: 580)
        }
        .defaultSize(width: 1080, height: 760)
        .windowResizability(.contentMinSize)
        #else
        WindowGroup {
            WorkspaceView()
        }
        #endif
    }
}
