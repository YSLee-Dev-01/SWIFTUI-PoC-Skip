#if !SKIP
#if canImport(NMapsMap)
@preconcurrency import NMapsMap
import SwiftUI

/// iOS 구현: `NMFMapView`를 `UIViewRepresentable`로 감싼다.
struct NaverMapPlatformView: UIViewRepresentable {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(pt). `contentInset`과 로고 마진에 적용한다.
    let contentInsets: EdgeInsets
    /// 지도를 만들 때 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    /// id가 바뀔 때만 한 번 적용한다(P3).
    let cameraCommand: MapCameraCommand?

    // MARK: - Life Cycle
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> NMFMapView {
        // 크기 0인 뷰에서 moveCamera를 하면 SDK가 좌표를 정확히 놓지 못한다(M3: 37.5666→37.56551).
        // SwiftUI가 실제 크기를 주기 전까지 쓸 임시 프레임을 준다.
        let mapView = NMFMapView(frame: CGRect(x: 0, y: 0, width: 320, height: 320))
        let coordinator = context.coordinator
        coordinator.defaultLogoMargin = mapView.logoMargin
        // 초기 카메라는 여기서 1회만. updateUIView에서 카메라를 건드리면 리렌더링마다 원위치로 튄다(P2).
        mapView.moveCamera(Self.makeCameraUpdate(for: MapCameraMove.moveTo(self.initialCamera)))
        // 이미 있던 명령은 재생하지 않는다(지도를 다시 만들면 initialCamera부터 시작).
        coordinator.appliedCommandId = self.cameraCommand?.id
        self.applyInsets(to: mapView, coordinator: coordinator)
        return mapView
    }

    func updateUIView(_ uiView: NMFMapView, context: Context) {
        self.applyInsets(to: uiView, coordinator: context.coordinator)
        self.applyCameraCommand(to: uiView, coordinator: context.coordinator)
    }
}

// MARK: - Coordinator
extension NaverMapPlatformView {
    final class Coordinator {
        // MARK: - Properties
        var defaultLogoMargin: UIEdgeInsets = .zero
        var appliedInsets: EdgeInsets?
        var appliedCommandId: Int?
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
        // keepCamera: true — 카메라 좌표를 유지하고 콘텐츠 영역만 바꾼다(M3 결정 2). 중심 좌표는 항상 "패딩을 뺀 영역의 중심".
        mapView.setContentInset(insets, keepCamera: true)
        mapView.logoMargin = UIEdgeInsets(
            top: base.top + insets.top,
            left: base.left + insets.left,
            bottom: base.bottom + insets.bottom,
            right: base.right + insets.right
        )
        let camera = mapView.cameraPosition
        logger.debug("NaverMapView(iOS): insets 적용 \(String(describing: insets)) 카메라 \(describeCamera(latitude: camera.target.lat, longitude: camera.target.lng, zoom: camera.zoom))")
    }

    func applyCameraCommand(to mapView: NMFMapView, coordinator: Coordinator) {
        guard let command = self.cameraCommand, coordinator.appliedCommandId != command.id else {
            return
        }
        coordinator.appliedCommandId = command.id
        let update = Self.makeCameraUpdate(for: command.move)
        update.animation = Self.sdkAnimation(command.animation)
        update.animationDuration = command.duration
        let commandId = command.id
        mapView.moveCamera(update) { [weak mapView] isCancelled in
            guard let mapView else {
                return
            }
            let camera = mapView.cameraPosition
            let result = isCancelled ? "취소" : "완료"
            logger.info("Camera(iOS): \(result) id=\(commandId) \(describeCamera(latitude: camera.target.lat, longitude: camera.target.lng, zoom: camera.zoom))")
        }
    }

    static func makeCameraUpdate(for move: MapCameraMove) -> NMFCameraUpdate {
        switch move {
        case .moveTo(let camera):
            let target = NMGLatLng(lat: camera.target.latitude, lng: camera.target.longitude)
            return NMFCameraUpdate(scrollTo: target, zoomTo: camera.zoom)
        case .zoomBy(let delta):
            // iOS에는 cameraUpdateWithZoomBy가 없어 params로 만든다(Android는 CameraUpdate.zoomBy).
            let params = NMFCameraUpdateParams()
            params.zoom(by: delta)
            return NMFCameraUpdate(params: params)
        }
    }

    static func sdkAnimation(_ animation: MapCameraAnimation) -> NMFCameraUpdateAnimation {
        switch animation {
        case .none:
            return .none
        case .linear:
            return .linear
        case .easing:
            return .easeIn
        case .fly:
            return .fly
        }
    }
}
#else
import SwiftUI

/// macOS 호스트 빌드용 placeholder. NMapsMap에 macOS 슬라이스가 없다.
struct NaverMapPlatformView: View {
    // MARK: - Properties
    let contentInsets: EdgeInsets
    let initialCamera: MapCamera
    let cameraCommand: MapCameraCommand?

    // MARK: - View
    var body: some View {
        Text(verbatim: "NMapsMap is unavailable on this platform")
    }
}
#endif
#endif
