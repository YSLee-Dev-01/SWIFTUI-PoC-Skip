import SwiftUI

enum ContentTab: String, Hashable {
    case map
    case camera
    case marker
    case overlay
    case location
    case style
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
            MarkerDemoView()
                .tabItem { Label("Marker", systemImage: "mappin") }
                .tag(ContentTab.marker)
            OverlayDemoView()
                .tabItem { Label("Overlay", systemImage: "scribble") }
                .tag(ContentTab.overlay)
            LocationDemoView()
                .tabItem { Label("Location", systemImage: "location.fill") }
                .tag(ContentTab.location)
            StyleDemoView()
                .tabItem { Label("Style", systemImage: "square.3.layers.3d") }
                .tag(ContentTab.style)
        }
    }
}
