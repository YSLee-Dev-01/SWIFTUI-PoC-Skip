import SwiftUI

/// 최상위 탭. `location`·`style`은 M10에서 Lab으로 옮겼지만, 이전 실행 인자(`-tab location`)와의 호환을 위해 남겨 두고 Lab 경로로 바꾼다.
enum ContentTab: String, Hashable {
    case map
    case camera
    case marker
    case overlay
    case lab
    case location
    case style
}

struct ContentView: View {
    // MARK: - Properties
    @AppStorage("tab") private var tab = ContentTab.map
    /// Lab에서 처음 열 화면(실행 인자 `-labRoute scroll` 등). LabView가 읽는다.
    @AppStorage("labRoute") private var labRoute = ""

    // MARK: - View
    /// 탭은 5개까지만 둔다(iOS는 6개 이상이면 "더보기"로 접는다, M9 관찰).
    /// Android 아이콘은 SkipUI가 Material 아이콘으로 바꿔 주는 SF Symbol만 쓴다(목록 밖 이름은 ⚠️, M1). iOS는 원래 심볼을 쓴다.
    var body: some View {
        TabView(selection: self.$tab) {
            MapLayoutDemoView()
                .tabItem { Label("Map", systemImage: Self.icon(ios: "map.fill", android: "house")) }
                .tag(ContentTab.map)
            CameraDemoView()
                .tabItem { Label("Camera", systemImage: Self.icon(ios: "scope", android: "safari")) }
                .tag(ContentTab.camera)
            MarkerDemoView()
                .tabItem { Label("Marker", systemImage: "mappin.circle") }
                .tag(ContentTab.marker)
            OverlayDemoView()
                .tabItem { Label("Overlay", systemImage: Self.icon(ios: "scribble", android: "pencil")) }
                .tag(ContentTab.overlay)
            LabView()
                .tabItem { Label("Lab", systemImage: "list.bullet") }
                .tag(ContentTab.lab)
        }
        .onAppear {
            // 이전 실행 인자 호환: -tab location / -tab style → Lab에서 해당 화면을 push
            if self.tab == .location || self.tab == .style {
                self.labRoute = self.tab.rawValue
                self.tab = .lab
            }
        }
    }
}

// MARK: - Method
private extension ContentView {
    static func icon(ios: String, android: String) -> String {
        #if SKIP
        return android
        #else
        return ios
        #endif
    }
}
