#if !SKIP
#if canImport(NMapsMap)
@preconcurrency import NMapsMap
import SwiftUI

/// iOS 구현: `NMFMapView`를 `UIViewRepresentable`로 감싼다.
struct NaverMapPlatformView: UIViewRepresentable {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(pt). `contentInset`과 로고 마진에 적용한다.
    let contentInsets: EdgeInsets

    // MARK: - Life Cycle
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> NMFMapView {
        let mapView = NMFMapView(frame: .zero)
        context.coordinator.defaultLogoMargin = mapView.logoMargin
        logger.debug("NaverMapView(iOS): 기본 logoMargin=\(String(describing: mapView.logoMargin))")
        self.applyInsets(to: mapView, coordinator: context.coordinator)
        return mapView
    }

    func updateUIView(_ uiView: NMFMapView, context: Context) {
        self.applyInsets(to: uiView, coordinator: context.coordinator)
    }
}

// MARK: - Coordinator
extension NaverMapPlatformView {
    final class Coordinator {
        // MARK: - Properties
        var defaultLogoMargin: UIEdgeInsets = .zero
        var appliedInsets: EdgeInsets?
    }
}

// MARK: - Method
private extension NaverMapPlatformView {
    /// 값이 바뀐 경우에만 적용한다. leading/trailing → left/right (LTR 전제).
    func applyInsets(to mapView: NMFMapView, coordinator: Coordinator) {
        guard coordinator.appliedInsets != self.contentInsets else {
            return
        }
        coordinator.appliedInsets = self.contentInsets
        let insets = UIEdgeInsets(
            top: self.contentInsets.top,
            left: self.contentInsets.leading,
            bottom: self.contentInsets.bottom,
            right: self.contentInsets.trailing
        )
        let base = coordinator.defaultLogoMargin
        // contentInset 변경은 keepCamera:NO와 같다: 보이는 지도는 유지되고 카메라 중심만 바뀐다(NMFMapView.h).
        mapView.contentInset = insets
        mapView.logoMargin = UIEdgeInsets(
            top: base.top + insets.top,
            left: base.left + insets.left,
            bottom: base.bottom + insets.bottom,
            right: base.right + insets.right
        )
        logger.debug("NaverMapView(iOS): insets 적용 \(String(describing: insets)) bounds=\(String(describing: mapView.bounds.size))")
    }
}
#else
import SwiftUI

/// macOS 호스트 빌드용 placeholder. NMapsMap에 macOS 슬라이스가 없다.
struct NaverMapPlatformView: View {
    // MARK: - Properties
    let contentInsets: EdgeInsets

    // MARK: - View
    var body: some View {
        Text(verbatim: "NMapsMap is unavailable on this platform")
    }
}
#endif
#endif
