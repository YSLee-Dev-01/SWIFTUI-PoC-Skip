#if !SKIP
#if canImport(NMapsMap)
@preconcurrency import NMapsMap
import SwiftUI

/// iOS 구현: `NMFMapView`를 `UIViewRepresentable`로 감싼다.
struct NaverMapPlatformView: UIViewRepresentable {
    // MARK: - Life Cycle
    func makeUIView(context: Context) -> NMFMapView {
        NMFMapView(frame: .zero)
    }

    func updateUIView(_ uiView: NMFMapView, context: Context) {
    }
}
#else
import SwiftUI

/// macOS 호스트 빌드용 placeholder. NMapsMap에 macOS 슬라이스가 없다.
struct NaverMapPlatformView: View {
    // MARK: - View
    var body: some View {
        Text(verbatim: "NMapsMap is unavailable on this platform")
    }
}
#endif
#endif
