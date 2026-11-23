import SwiftUI

/// M2 검증용 레이아웃 모드.
enum MapLayoutMode: String, CaseIterable, Identifiable {
    case fullScreen
    case safeArea
    case fixedHeight
    case withSiblings

    // MARK: - Properties
    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .fullScreen:
            return "전체"
        case .safeArea:
            return "Safe"
        case .fixedHeight:
            return "300"
        case .withSiblings:
            return "배치"
        }
    }
}

/// M2 데모: 지도를 여러 SwiftUI 레이아웃에 넣고 크기·safe area 여백을 확인한다.
///
/// 모드 Picker는 지도 위 `VStack`에 둔다(지도 위 overlay는 M10 범위).
struct MapLayoutDemoView: View {
    // MARK: - Properties
    /// iOS 시뮬레이터는 실행 인자 `-mapLayoutMode safeArea`로도 지정할 수 있다(UserDefaults argument domain).
    @AppStorage("mapLayoutMode") private var mode = MapLayoutMode.fullScreen
    @State private var layoutInfo: MapLayoutInfo?

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Picker("Layout", selection: self.$mode) {
                    ForEach(MapLayoutMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(self.captionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            self.modeContent
        }
    }
}

// MARK: - View
private extension MapLayoutDemoView {
    @ViewBuilder
    var modeContent: some View {
        switch self.mode {
        case .fullScreen:
            NaverMapView(onLayoutChange: self.updateLayoutInfo)
        case .safeArea:
            NaverMapView(ignoresSafeArea: false, onLayoutChange: self.updateLayoutInfo)
        case .fixedHeight:
            VStack(spacing: 0) {
                // 화면 가장자리에 닿지 않는 레이아웃 → ignoresSafeArea: false (NaverMapView 문서 참고)
                NaverMapView(ignoresSafeArea: false, onLayoutChange: self.updateLayoutInfo)
                    .frame(height: 300)
                Text("고정 높이 300. 이 텍스트는 지도에 가려지지 않아야 한다.")
                    .font(.footnote)
                    .padding()
                Spacer()
            }
        case .withSiblings:
            VStack(spacing: 0) {
                Text("헤더")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.orange.opacity(0.3))
                NaverMapView(ignoresSafeArea: false, onLayoutChange: self.updateLayoutInfo)
                Text("푸터")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.orange.opacity(0.3))
            }
        }
    }

    var captionText: String {
        guard let info = self.layoutInfo else {
            return "지도 레이아웃 정보 없음"
        }
        let width = Int(info.size.width)
        let height = Int(info.size.height)
        let insets = info.insets
        return "지도 \(width)×\(height) · inset T\(Int(insets.top)) L\(Int(insets.leading)) B\(Int(insets.bottom)) R\(Int(insets.trailing))"
    }
}

// MARK: - Method
private extension MapLayoutDemoView {
    func updateLayoutInfo(_ info: MapLayoutInfo) {
        self.layoutInfo = info
        logger.info("MapLayoutDemo[\(self.mode.rawValue)]: size=\(Int(info.size.width))x\(Int(info.size.height)) insets T\(Int(info.insets.top)) L\(Int(info.insets.leading)) B\(Int(info.insets.bottom)) R\(Int(info.insets.trailing))")
    }
}
