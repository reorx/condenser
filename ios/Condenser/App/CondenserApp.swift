import SwiftUI

@main
struct CondenserApp: App {
    @State private var session = AuthSession()

    var body: some Scene {
        WindowGroup {
            Group {
                if let reader = session.reader {
                    MainView()
                        .id(reader.scope.id)
                } else {
                    LoginView()
                }
            }
            .environment(session)
        }
        .commands { MacSidebarCommands() }
    }
}
