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
    /// id 기준 diff로 반영한다(M5, P4).
    let markers: [MapMarker]
    /// 폴리라인·폴리곤·원·경로선(M7). id 기준 diff로 반영한다.
    let overlays: [MapOverlay]
    /// 정보창을 열 마커 id(M6).
    let selectedMarkerId: String?
    /// 지도 → Swift 카메라 이벤트(M4).
    let onCameraEvent: (MapCameraEvent) -> Void
    let onMarkerTap: (String) -> Void
    let onMapTap: (MapCoordinate) -> Void
    let onInfoWindowTap: (String) -> Void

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
        self.updateCallbacks(of: coordinator)
        // P1: NMFMapView에 카메라·터치 델리게이트를 단다(deprecated `delegate` 대신). touchDelegate는 weak.
        mapView.addCameraDelegate(delegate: coordinator)
        mapView.touchDelegate = coordinator
        // 초기 카메라는 여기서 1회만. updateUIView에서 카메라를 건드리면 리렌더링마다 원위치로 튄다(P2).
        mapView.moveCamera(Self.makeCameraUpdate(for: MapCameraMove.moveTo(self.initialCamera)))
        // 이미 있던 명령은 재생하지 않는다(지도를 다시 만들면 initialCamera부터 시작).
        coordinator.appliedCommandId = self.cameraCommand?.id
        self.applyInsets(to: mapView, coordinator: coordinator)
        self.applyMarkers(to: mapView, coordinator: coordinator)
        self.applyInfoWindow(coordinator: coordinator)
        self.applyOverlays(to: mapView, coordinator: coordinator)
        // makeUIView(뷰 업데이트) 도중에 Observable 상태를 바꾸지 않도록 다음 런루프에서 알린다.
        DispatchQueue.main.async { [weak mapView, weak coordinator] in
            guard let mapView, let coordinator, !coordinator.isDismantled else {
                return
            }
            coordinator.onCameraEvent(.ready(Self.makeCamera(from: mapView.cameraPosition)))
        }
        return mapView
    }

    func updateUIView(_ uiView: NMFMapView, context: Context) {
        // 최신 클로저로 교체(오래된 캡처 방지).
        self.updateCallbacks(of: context.coordinator)
        self.applyInsets(to: uiView, coordinator: context.coordinator)
        self.applyMarkers(to: uiView, coordinator: context.coordinator)
        self.applyInfoWindow(coordinator: context.coordinator)
        self.applyOverlays(to: uiView, coordinator: context.coordinator)
        self.applyCameraCommand(to: uiView, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ uiView: NMFMapView, coordinator: Coordinator) {
        uiView.removeCameraDelegate(delegate: coordinator)
        uiView.touchDelegate = nil
        coordinator.infoWindow.close()
        coordinator.openedInfoMarkerId = nil
        for marker in coordinator.sdkMarkers.values {
            marker.mapView = nil
        }
        coordinator.sdkMarkers.removeAll()
        coordinator.appliedMarkers.removeAll()
        for overlay in coordinator.sdkOverlays.values {
            overlay.mapView = nil
        }
        coordinator.sdkOverlays.removeAll()
        coordinator.appliedOverlays.removeAll()
        coordinator.requestedOverlays = nil
        coordinator.isDismantled = true
        // 뷰 업데이트 도중에 Observable 상태를 바꾸지 않도록 다음 런루프에서 알린다.
        let onCameraEvent = coordinator.onCameraEvent
        DispatchQueue.main.async {
            onCameraEvent(.destroyed)
        }
    }
}

// MARK: - Coordinator
extension NaverMapPlatformView {
    @MainActor
    final class Coordinator: NSObject {
        // MARK: - Properties
        var defaultLogoMargin: UIEdgeInsets = .zero
        var appliedInsets: EdgeInsets?
        var appliedCommandId: Int?
        var onCameraEvent: (MapCameraEvent) -> Void = { _ in }
        var onMarkerTap: (String) -> Void = { _ in }
        var onMapTap: (MapCoordinate) -> Void = { _ in }
        /// P4: id → SDK 마커 / 마지막으로 적용한 값.
        var sdkMarkers: [String: NMFMarker] = [:]
        var appliedMarkers: [String: MapMarker] = [:]
        /// 공통 에셋 이미지 캐시(이름 → 이미지). 같은 이미지를 마커마다 새로 만들지 않는다.
        var assetImages: [String: NMFOverlayImage] = [:]
        /// M7: id → SDK 오버레이 / 마지막으로 적용한 값 / 마지막으로 로그한 잘못된 형상.
        var sdkOverlays: [String: NMFOverlay] = [:]
        var appliedOverlays: [String: MapOverlay] = [:]
        var loggedInvalidOverlays: [String] = []
        /// 마지막으로 diff를 계산한 목록. 같으면 diff를 건너뛴다(Android `requestedOverlays`와 같은 조건, M7 리뷰).
        var requestedOverlays: [MapOverlay]?
        /// 지도 하나에 정보창 하나(M6). 텍스트는 dataSource의 title로 바꾸고 invalidate한다.
        let infoWindow = NMFInfoWindow()
        let infoTextSource = NMFInfoWindowDefaultTextSource.data()
        var openedInfoMarkerId: String?
        var openedInfoText: String?
        var onInfoWindowTap: (String) -> Void = { _ in }
        /// dismantle 뒤 늦게 도착한 `.ready`를 막는다.
        var isDismantled = false
        /// `cameraIsChanging`에는 animated가 없어 시작(will) 시점 값을 재사용한다(Android `onCameraChange`와 의미 통일).
        var isAnimatedChange = false

        // MARK: - Init
        override init() {
            super.init()
            self.infoWindow.dataSource = self.infoTextSource
            // 정보창 탭은 소비해 지도 탭으로 넘기지 않는다.
            self.infoWindow.touchHandler = { [weak self] _ in
                guard let self, let id = self.openedInfoMarkerId else {
                    return true
                }
                logger.info("InfoWindow(iOS): 탭 id=\(id)")
                self.onInfoWindowTap(id)
                return true
            }
        }
    }
}

// MARK: - NMFMapViewCameraDelegate
extension NaverMapPlatformView.Coordinator: NMFMapViewCameraDelegate {
    func mapView(_ mapView: NMFMapView, cameraWillChangeByReason reason: Int, animated: Bool) {
        self.isAnimatedChange = animated
        self.onCameraEvent(.changing(NaverMapPlatformView.makeCamera(from: mapView.cameraPosition), reason: MapCameraChangeReason(sdkValue: reason), animated: animated))
    }

    func mapView(_ mapView: NMFMapView, cameraIsChangingByReason reason: Int) {
        self.onCameraEvent(.changing(NaverMapPlatformView.makeCamera(from: mapView.cameraPosition), reason: MapCameraChangeReason(sdkValue: reason), animated: self.isAnimatedChange))
    }

    func mapViewCameraIdle(_ mapView: NMFMapView) {
        let bounds = mapView.contentBounds
        let mapBounds = MapBounds(
            southWest: MapCoordinate(latitude: bounds.southWestLat, longitude: bounds.southWestLng),
            northEast: MapCoordinate(latitude: bounds.northEastLat, longitude: bounds.northEastLng)
        )
        self.onCameraEvent(.idle(NaverMapPlatformView.makeCamera(from: mapView.cameraPosition), bounds: mapBounds))
    }
}

// MARK: - NMFMapViewTouchDelegate
extension NaverMapPlatformView.Coordinator: NMFMapViewTouchDelegate {
    func mapView(_ mapView: NMFMapView, didTapMap latlng: NMGLatLng, point: CGPoint) {
        logger.info("Marker(iOS): 지도 탭 \(describeCamera(latitude: latlng.lat, longitude: latlng.lng, zoom: mapView.cameraPosition.zoom))")
        self.onMapTap(MapCoordinate(latitude: latlng.lat, longitude: latlng.lng))
    }
}

// MARK: - Method
private extension NaverMapPlatformView {
    func updateCallbacks(of coordinator: Coordinator) {
        coordinator.onCameraEvent = self.onCameraEvent
        coordinator.onMarkerTap = self.onMarkerTap
        coordinator.onMapTap = self.onMapTap
        coordinator.onInfoWindowTap = self.onInfoWindowTap
    }

    /// M7: id 기준 diff. 종류가 바뀌면 다시 만들고, 형상·스타일은 바뀐 쪽만 다시 설정한다.
    func applyOverlays(to mapView: NMFMapView, coordinator: Coordinator) {
        guard coordinator.requestedOverlays != self.overlays else {
            return
        }
        coordinator.requestedOverlays = self.overlays
        let diff = MapOverlayDiff(applied: coordinator.appliedOverlays, overlays: self.overlays)
        if diff.invalid != coordinator.loggedInvalidOverlays {
            coordinator.loggedInvalidOverlays = diff.invalid
            for message in diff.invalid {
                logger.error("Overlay(iOS): 잘못된 형상 건너뜀 \(message)")
            }
        }
        guard !diff.isEmpty else {
            return
        }
        for id in diff.removedIds {
            coordinator.sdkOverlays[id]?.mapView = nil
            coordinator.sdkOverlays[id] = nil
            coordinator.appliedOverlays[id] = nil
        }
        for overlay in diff.added {
            guard let sdkOverlay = Self.makeOverlay(overlay) else {
                logger.error("Overlay(iOS): SDK 생성 실패 id=\(overlay.id) kind=\(overlay.kind.rawValue)")
                continue
            }
            Self.applyStyle(of: overlay, to: sdkOverlay)
            sdkOverlay.mapView = mapView
            coordinator.sdkOverlays[overlay.id] = sdkOverlay
            coordinator.appliedOverlays[overlay.id] = overlay
        }
        for update in diff.updated {
            guard let sdkOverlay = coordinator.sdkOverlays[update.new.id] else {
                logger.error("Overlay(iOS): 갱신 대상 SDK 오버레이 없음 id=\(update.new.id)")
                continue
            }
            if update.isGeometryChanged {
                Self.applyGeometry(of: update.new, to: sdkOverlay)
            }
            if update.isStyleChanged {
                Self.applyStyle(of: update.new, to: sdkOverlay)
            }
            coordinator.appliedOverlays[update.new.id] = update.new
        }
        logger.info("Overlay(iOS): \(diff.logDescription(total: coordinator.sdkOverlays.count))")
    }

    static func makeOverlay(_ overlay: MapOverlay) -> NMFOverlay? {
        let points = overlay.coordinates.map { NMGLatLng(lat: $0.latitude, lng: $0.longitude) }
        switch overlay.kind {
        case .polyline:
            return NMFPolylineOverlay(points)
        case .polygon:
            return NMFPolygonOverlay(points)
        case .circle:
            return NMFCircleOverlay(points[0], radius: overlay.radius)
        case .path:
            return NMFPath(points: points)
        }
    }

    static func applyGeometry(of overlay: MapOverlay, to sdkOverlay: NMFOverlay) {
        let points = overlay.coordinates.map { NMGLatLng(lat: $0.latitude, lng: $0.longitude) }
        if let polyline = sdkOverlay as? NMFPolylineOverlay {
            polyline.line = NMGLineString(points: points)
        } else if let polygon = sdkOverlay as? NMFPolygonOverlay {
            polygon.polygon = NMGPolygon(ring: NMGLineString(points: points))
        } else if let circle = sdkOverlay as? NMFCircleOverlay {
            circle.center = points[0]
            circle.radius = overlay.radius
        } else if let path = sdkOverlay as? NMFPath {
            path.path = NMGLineString(points: points)
        }
    }

    /// 두께·패턴은 pt 그대로. 실선이면 패턴을 빈 배열로 **명시**한다(P9).
    static func applyStyle(of overlay: MapOverlay, to sdkOverlay: NMFOverlay) {
        let pattern: [NSNumber] = overlay.dash > 0.0 ? [NSNumber(value: overlay.dash), NSNumber(value: overlay.gap)] : []
        if let polyline = sdkOverlay as? NMFPolylineOverlay {
            polyline.width = overlay.strokeWidth
            polyline.color = Self.makeUIColor(overlay.strokeColor)
            polyline.pattern = pattern
            polyline.capType = .round
            polyline.joinType = .round
        } else if let polygon = sdkOverlay as? NMFPolygonOverlay {
            polygon.fillColor = Self.makeUIColor(overlay.fillColor)
            // iOS 폴리곤 테두리는 NSUInteger(정수 pt)만 받는다(SDK 제약, M7). 원·폴리라인은 소수 pt 가능.
            polygon.outlineWidth = UInt(overlay.strokeWidth.rounded())
            polygon.outlineColor = Self.makeUIColor(overlay.strokeColor)
            polygon.outlinePattern = pattern
        } else if let circle = sdkOverlay as? NMFCircleOverlay {
            circle.fillColor = Self.makeUIColor(overlay.fillColor)
            circle.outlineWidth = overlay.strokeWidth
            circle.outlineColor = Self.makeUIColor(overlay.strokeColor)
        } else if let path = sdkOverlay as? NMFPath {
            path.width = overlay.strokeWidth
            path.outlineWidth = 1.0
            path.color = Self.makeUIColor(overlay.strokeColor)
            path.outlineColor = .white
            path.passedColor = Self.makeUIColor(overlay.passedColor)
            path.passedOutlineColor = .white
            path.progress = overlay.progress
        }
    }

    static func makeUIColor(_ color: MapColor) -> UIColor {
        UIColor(red: CGFloat(color.red) / 255.0, green: CGFloat(color.green) / 255.0, blue: CGFloat(color.blue) / 255.0, alpha: CGFloat(color.alpha))
    }

    /// 선택 id·텍스트가 바뀌었을 때만 정보창을 열고 닫거나 다시 그린다(M6). 선택된 마커가 없으면 닫는다.
    func applyInfoWindow(coordinator: Coordinator) {
        var targetId: String?
        if let id = self.selectedMarkerId, coordinator.sdkMarkers[id] != nil {
            targetId = id
        }
        let text = targetId.flatMap { coordinator.appliedMarkers[$0]?.infoWindowText }
        guard targetId != coordinator.openedInfoMarkerId || text != coordinator.openedInfoText else {
            return
        }
        guard let id = targetId, let sdkMarker = coordinator.sdkMarkers[id], let text else {
            coordinator.infoWindow.close()
            logger.info("InfoWindow(iOS): 닫힘 (이전 id=\(coordinator.openedInfoMarkerId ?? "-"))")
            coordinator.openedInfoMarkerId = nil
            coordinator.openedInfoText = nil
            return
        }
        coordinator.infoTextSource.title = text
        if coordinator.openedInfoMarkerId == id {
            coordinator.infoWindow.invalidate()
            logger.info("InfoWindow(iOS): 텍스트 갱신 id=\(id) text=\(text)")
        } else {
            coordinator.infoWindow.open(with: sdkMarker)
            logger.info("InfoWindow(iOS): 열림 id=\(id) text=\(text)")
        }
        coordinator.openedInfoMarkerId = id
        coordinator.openedInfoText = text
    }

    /// 아이콘·틴트 적용(M6). 틴트는 가산 혼합이라 `tinted`만 검정 아이콘 + 지정색, 나머지는 틴트를 지운다.
    static func applyIcon(of marker: MapMarker, to sdkMarker: NMFMarker, coordinator: Coordinator) {
        switch marker.icon {
        case .sdkDefault:
            sdkMarker.iconImage = NMF_MARKER_IMAGE_DEFAULT
            sdkMarker.iconTintColor = .clear
        case .tinted:
            sdkMarker.iconImage = NMF_MARKER_IMAGE_BLACK
            sdkMarker.iconTintColor = Self.makeColor(marker)
        case .asset(let name):
            let image = coordinator.assetImages[name] ?? NMFOverlayImage(name: name, in: Bundle.module)
            if coordinator.assetImages[name] == nil {
                coordinator.assetImages[name] = image
                if image.imageWidth == 0 {
                    logger.error("Marker(iOS): 에셋 \(name)을 찾지 못함(크기 0)")
                }
                logger.info("Marker(iOS): 에셋 \(name) 크기 \(image.imageWidth)x\(image.imageHeight)pt scale=\(image.imageScale)")
            }
            sdkMarker.iconImage = image
            sdkMarker.iconTintColor = .clear
        }
    }

    /// P4: id 기준 diff. 바뀌지 않은 마커는 건드리지 않고, 바뀐 속성만 설정한다.
    func applyMarkers(to mapView: NMFMapView, coordinator: Coordinator) {
        let diff = MapMarkerDiff(applied: coordinator.appliedMarkers, markers: self.markers)
        guard !diff.isEmpty else {
            return
        }
        for id in diff.removedIds {
            coordinator.sdkMarkers[id]?.mapView = nil
            coordinator.sdkMarkers[id] = nil
            coordinator.appliedMarkers[id] = nil
        }
        for marker in diff.added {
            let sdkMarker = NMFMarker()
            sdkMarker.position = NMGLatLng(lat: marker.coordinate.latitude, lng: marker.coordinate.longitude)
            sdkMarker.captionText = marker.caption
            Self.applyIcon(of: marker, to: sdkMarker, coordinator: coordinator)
            let id = marker.id
            // P5: true를 반환해 이벤트를 소비한다 → 지도 탭(didTapMap)으로 넘어가지 않는다.
            sdkMarker.touchHandler = { [weak coordinator] _ in
                logger.info("Marker(iOS): 마커 탭 id=\(id)")
                coordinator?.onMarkerTap(id)
                return true
            }
            sdkMarker.mapView = mapView
            coordinator.sdkMarkers[id] = sdkMarker
            coordinator.appliedMarkers[id] = marker
        }
        for update in diff.updated {
            guard let sdkMarker = coordinator.sdkMarkers[update.new.id] else {
                logger.error("Marker(iOS): 갱신 대상 SDK 마커 없음 id=\(update.new.id)")
                continue
            }
            if update.old.coordinate != update.new.coordinate {
                sdkMarker.position = NMGLatLng(lat: update.new.coordinate.latitude, lng: update.new.coordinate.longitude)
            }
            if update.old.caption != update.new.caption {
                sdkMarker.captionText = update.new.caption
            }
            if update.old.icon != update.new.icon || update.old.tint != update.new.tint {
                Self.applyIcon(of: update.new, to: sdkMarker, coordinator: coordinator)
            }
            coordinator.appliedMarkers[update.new.id] = update.new
        }
        logger.info("Marker(iOS): \(diff.logDescription(total: coordinator.sdkMarkers.count))")
    }

    static func makeColor(_ marker: MapMarker) -> UIColor {
        UIColor(red: CGFloat(marker.red) / 255.0, green: CGFloat(marker.green) / 255.0, blue: CGFloat(marker.blue) / 255.0, alpha: 1.0)
    }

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

    static func makeCamera(from position: NMFCameraPosition) -> MapCamera {
        MapCamera(target: MapCoordinate(latitude: position.target.lat, longitude: position.target.lng), zoom: position.zoom)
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
    let markers: [MapMarker]
    let overlays: [MapOverlay]
    let selectedMarkerId: String?
    let onCameraEvent: (MapCameraEvent) -> Void
    let onMarkerTap: (String) -> Void
    let onMapTap: (MapCoordinate) -> Void
    let onInfoWindowTap: (String) -> Void

    // MARK: - View
    var body: some View {
        Text(verbatim: "NMapsMap is unavailable on this platform")
    }
}
#endif
#endif
