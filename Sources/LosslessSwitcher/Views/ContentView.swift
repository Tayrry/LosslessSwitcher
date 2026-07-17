import SwiftUI

struct ContentView: View {
    @ObservedObject var store: SwitcherStore

    var body: some View {
        DetailView(store: store)
            .tint(Color(nsColor: store.themeColor))
    }
}
