import SwiftUI

@main
struct LGRemoteApp: App {
    @State private var client = LGTVClient()
    @State private var airMouse = AirMouseController()

    var body: some Scene {
        WindowGroup {
            // Unit tests start the whole app. Without this it would pair with the real TV and put a
            // PIN on its screen in the middle of a film.
            if NSClassFromString("XCTestCase") == nil {
                ContentView(client: client, airMouse: airMouse)
                    .preferredColorScheme(.dark)
            }
        }
    }
}
