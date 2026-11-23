import SwiftUI

enum ContentTab: String, Hashable {
    case map
    case camera
}

struct ContentView: View {
    // MARK: - Properties
    @AppStorage("tab") var tab = ContentTab.map

    // MARK: - View
    var body: some View {
        TabView(selection: $tab) {
            MapLayoutDemoView()
                .tabItem { Label("Map", systemImage: "map.fill") }
                .tag(ContentTab.map)
            CameraDemoView()
                .tabItem { Label("Camera", systemImage: "scope") }
                .tag(ContentTab.camera)
        }
    }
}
