import SwiftUI

struct KodamaMenuBarExample: App {
    var body: some Scene {
        MenuBarExtra {
            MenuPanelView()
        } label: {
            Image("KodamaStatus")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
                .accessibilityLabel("Kodama")
        }
        .menuBarExtraStyle(.window)
    }
}
