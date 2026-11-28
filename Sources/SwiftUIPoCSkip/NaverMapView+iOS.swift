#if !SKIP
#if canImport(NMapsMap)
import CoreLocation
@preconcurrency import NMapsMap
import SwiftUI

/// iOS 구현: `NMFNaverMapView`(컨트롤 내장, M9)를 `UIViewRepresentable`로 감싸고, 지도 API는 안쪽 `mapView`(`NMFMapView`)로 쓴다.
struct NaverMapPlatformView: UIViewRepresentable {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(pt). `contentInset`과 로고 마진에 적용한다.
    let contentInsets: EdgeInsets
    /// 지도를 만들 때 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    /// id가 바뀔 때만 한 번 적용한다(P3).
    let cameraCommand: MapCameraCommand?
    /// 현위치 모드 명령(M8). id가 바뀔 때만 한 번 적용한다.
    let locationCommand: MapLocationCommand?
    /// id 기준 diff로 반영한다(M5, P4).
    let markers: [MapMarker]
    /// 값이 있으면 `markers`를 SDK 클러스터러로 표시한다(M12, P13).
    let clustering: MapClustering?
    /// 폴리라인·폴리곤·원·경로선(M7). id 기준 diff로 반영한다.
    let overlays: [MapOverlay]
    /// 지도 유형·레이어·야간 모드·컨트롤(M9). 바뀐 항목만 적용한다.
    let appearance: ResolvedMapAppearance
    /// 정보창을 열 마커 id(M6).
    let selectedMarkerId: String?
    /// 지도 → Swift 카메라 이벤트(M4).
    let onCameraEvent: (MapCameraEvent) -> Void
    /// 지도 → Swift 현위치 이벤트(M8).
    let onLocationEvent: (MapLocationEvent) -> Void
    let onMarkerTap: (String) -> Void
    let onMapTap: (MapCoordinate) -> Void
    let onInfoWindowTap: (String) -> Void

    // MARK: - Life Cycle
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> NMFNaverMapView {
        // 크기 0인 뷰에서 moveCamera를 하면 SDK가 좌표를 정확히 놓지 못한다(M3: 37.5666→37.56551).
        // SwiftUI가 실제 크기를 주기 전까지 쓸 임시 프레임을 준다.
        // M9: UI 컨트롤은 NMFMapView에 없고 NMFNaverMapView(show* 속성)에만 있어 루트를 NMFNaverMapView로 둔다.
        let naverMapView = NMFNaverMapView(frame: CGRect(x: 0, y: 0, width: 320, height: 320))
        let mapView = naverMapView.mapView
        let coordinator = context.coordinator
        coordinator.defaultLogoMargin = mapView.logoMargin
        self.updateCallbacks(of: coordinator)
        // P1: NMFMapView에 카메라·터치 델리게이트를 단다(deprecated `delegate` 대신). touchDelegate는 weak.
        mapView.addCameraDelegate(delegate: coordinator)
        mapView.touchDelegate = coordinator
        // M8: 모드 변경(SDK의 자동 전환 포함)은 option delegate로, 위치는 SDK 공유 위치 관리자로 받는다.
        mapView.addOptionDelegate(delegate: coordinator)
        NMFLocationManager.sharedInstance().add(coordinator)
        coordinator.mapView = mapView
        coordinator.authorizationObserver.onChange = { [weak coordinator] in
            coordinator?.reportAuthorization()
            coordinator?.resolvePendingTrackingMode()
        }
        coordinator.locationManager.delegate = coordinator.authorizationObserver
        // 초기 카메라는 여기서 1회만. updateUIView에서 카메라를 건드리면 리렌더링마다 원위치로 튄다(P2).
        mapView.moveCamera(Self.makeCameraUpdate(for: MapCameraMove.moveTo(self.initialCamera)))
        // 이미 있던 명령은 재생하지 않는다(지도를 다시 만들면 initialCamera부터 시작).
        coordinator.appliedCommandId = self.cameraCommand?.id
        coordinator.appliedLocationCommandId = self.locationCommand?.id
        self.applyInsets(to: mapView, coordinator: coordinator)
        self.applyMarkers(to: mapView, coordinator: coordinator)
        self.applyInfoWindow(coordinator: coordinator)
        self.applyOverlays(to: mapView, coordinator: coordinator)
        self.applyAppearance(to: naverMapView, coordinator: coordinator)
        MapInstanceTracker.created(platform: "iOS")
        // makeUIView(뷰 업데이트) 도중에 Observable 상태를 바꾸지 않도록 다음 런루프에서 알린다.
        DispatchQueue.main.async { [weak mapView, weak coordinator] in
            guard let mapView, let coordinator, !coordinator.isDismantled else {
                return
            }
            coordinator.onCameraEvent(.ready(Self.makeCamera(from: mapView.cameraPosition)))
            coordinator.reportAuthorization()
        }
        return naverMapView
    }

    func updateUIView(_ naverMapView: NMFNaverMapView, context: Context) {
        let uiView = naverMapView.mapView
        // 최신 클로저로 교체(오래된 캡처 방지).
        self.updateCallbacks(of: context.coordinator)
        self.applyInsets(to: uiView, coordinator: context.coordinator)
        self.applyMarkers(to: uiView, coordinator: context.coordinator)
        self.applyInfoWindow(coordinator: context.coordinator)
        self.applyOverlays(to: uiView, coordinator: context.coordinator)
        self.applyAppearance(to: naverMapView, coordinator: context.coordinator)
        self.applyCameraCommand(to: uiView, coordinator: context.coordinator)
        self.applyLocationCommand(to: uiView, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ naverMapView: NMFNaverMapView, coordinator: Coordinator) {
        let uiView = naverMapView.mapView
        uiView.removeCameraDelegate(delegate: coordinator)
        uiView.touchDelegate = nil
        uiView.removeOptionDelegate(delegate: coordinator)
        NMFLocationManager.sharedInstance().remove(coordinator)
        uiView.positionMode = .disabled
        coordinator.locationManager.delegate = nil
        coordinator.pendingTrackingMode = nil
        coordinator.mapView = nil
        coordinator.infoWindow.close()
        coordinator.openedInfoMarkerId = nil
        for marker in coordinator.sdkMarkers.values {
            marker.mapView = nil
        }
        coordinator.sdkMarkers.removeAll()
        coordinator.appliedMarkers.removeAll()
        coordinator.clusterer?.clear()
        coordinator.clusterer?.mapView = nil
        coordinator.clusterer = nil
        coordinator.clusterKeys.removeAll()
        coordinator.appliedClustering = nil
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
        // M11: 해제 후 SDK 뷰와 Coordinator가 실제로 메모리에서 사라지는지 확인한다(SwiftUI가 참조를 놓을 시간을 준다).
        MapInstanceTracker.released(platform: "iOS")
        Self.checkDeallocation(probe: MapDeallocationProbe(naverMapView: naverMapView, coordinator: coordinator), intervals: [1.0, 4.0, 10.0], elapsed: 0.0)
    }
}

// MARK: - Lifecycle (M11)
/// 해제 확인용 weak 참조 묶음. 재확인 사이에 강한 참조를 들고 있지 않도록 이 객체만 넘긴다(M11 리뷰).
@MainActor
final class MapDeallocationProbe {
    // MARK: - Properties
    weak var naverMapView: NMFNaverMapView?
    weak var coordinator: AnyObject?

    // MARK: - Init
    init(naverMapView: NMFNaverMapView, coordinator: AnyObject) {
        self.naverMapView = naverMapView
        self.coordinator = coordinator
    }
}

private extension NaverMapPlatformView {
    /// 해제한 지도의 weak 참조가 비었는지 확인한다. 하나라도 남아 있으면 간격을 늘려 다시 확인한다(늦은 해제와 누수 구분).
    /// `intervals`는 확인 사이 간격(초)이다. [1, 4, 10]이면 누적 1초·5초·15초에 확인한다.
    static func checkDeallocation(probe: MapDeallocationProbe, intervals: [Double], elapsed: Double) {
        guard let interval = intervals.first else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            let total = elapsed + interval
            let remaining = Array(intervals.dropFirst())
            let isDeallocated = probe.naverMapView == nil && probe.coordinator == nil
            if !isDeallocated && !remaining.isEmpty {
                logger.info("Lifecycle(iOS): 해제 확인 \(Int(total * 1000.0))ms 아직 남아 있음 → 재확인")
                Self.checkDeallocation(probe: probe, intervals: remaining, elapsed: total)
                return
            }
            let detail = "NMFNaverMapView=\(probe.naverMapView == nil ? "nil" : "있음") Coordinator=\(probe.coordinator == nil ? "nil" : "있음") \(Int(total * 1000.0))ms"
            MapInstanceTracker.reportDeallocation(platform: "iOS", isDeallocated: isDeallocated, detail: detail)
        }
    }
}

// MARK: - Clustering (M12)
/// 클러스터러 키(P13). 같은 id면 같은 데이터로 본다(`isEqual`/`hash`를 id 기준으로 재정의).
final class MapClusterKey: NSObject, NMCClusteringKey, NSCopying {
    // MARK: - Properties
    let marker: MapMarker
    let position: NMGLatLng

    // MARK: - Init
    init(marker: MapMarker) {
        self.marker = marker
        self.position = NMGLatLng(lat: marker.coordinate.latitude, lng: marker.coordinate.longitude)
    }

    // MARK: - Method
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MapClusterKey else {
            return false
        }
        return other.marker.id == self.marker.id
    }

    override var hash: Int {
        self.marker.id.hashValue
    }

    /// 불변 객체라 자기 자신을 돌려준다.
    func copy(with zone: NSZone? = nil) -> Any {
        self
    }
}

/// leaf(낱개) 마커 업데이터(P14). SDK 기본 처리 뒤 공통 마커의 캡션·아이콘·탭을 붙인다.
@MainActor
final class MapLeafMarkerUpdater: NSObject, NMCLeafMarkerUpdater {
    // MARK: - Properties
    private weak var coordinator: NaverMapPlatformView.Coordinator?
    private let defaultUpdater = NMCDefaultLeafMarkerUpdater()

    // MARK: - Init
    init(coordinator: NaverMapPlatformView.Coordinator) {
        self.coordinator = coordinator
    }

    // MARK: - Method
    /// 헤더에는 호출 스레드가 적혀 있지 않다. 메인 스레드가 아니면 `assumeIsolated`가 즉시 크래시하는데,
    /// 5,000개 추가·갱신·줌 애니메이션·leaf 탭 시나리오에서 한 번도 크래시하지 않았다(M12 실측: 메인 스레드에서 호출).
    nonisolated func updateLeafMarker(_ info: NMCLeafMarkerInfo, _ marker: NMFMarker) {
        MainActor.assumeIsolated {
            self.defaultUpdater.updateLeafMarker(info, marker)
            guard let key = info.key as? MapClusterKey, let coordinator = self.coordinator else {
                return
            }
            let id = key.marker.id
            marker.captionText = key.marker.caption
            NaverMapPlatformView.applyIcon(of: key.marker, to: marker, coordinator: coordinator)
            marker.touchHandler = { [weak coordinator] _ in
                logger.info("Marker(iOS): 클러스터 leaf 탭 id=\(id)")
                coordinator?.onMarkerTap(id)
                return true
            }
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
        var onLocationEvent: (MapLocationEvent) -> Void = { _ in }
        var onMarkerTap: (String) -> Void = { _ in }
        var onMapTap: (MapCoordinate) -> Void = { _ in }
        /// P4: id → SDK 마커 / 마지막으로 적용한 값.
        var sdkMarkers: [String: NMFMarker] = [:]
        var appliedMarkers: [String: MapMarker] = [:]
        /// M12: 클러스터링 모드의 클러스터러와 id → 키. `appliedMarkers`는 두 모드가 함께 쓴다.
        var clusterer: NMCClusterer<MapClusterKey>?
        var clusterKeys: [String: MapClusterKey] = [:]
        var appliedClustering: MapClustering?
        /// P14: leaf 마커에 캡션·아이콘·탭을 붙인다. 클러스터러가 약하게 잡지 않도록 Coordinator가 보관한다.
        lazy var leafMarkerUpdater = MapLeafMarkerUpdater(coordinator: self)
        /// 공통 에셋 이미지 캐시(이름 → 이미지). 같은 이미지를 마커마다 새로 만들지 않는다.
        var assetImages: [String: NMFOverlayImage] = [:]
        /// M7: id → SDK 오버레이 / 마지막으로 적용한 값 / 마지막으로 로그한 잘못된 형상.
        var sdkOverlays: [String: NMFOverlay] = [:]
        var appliedOverlays: [String: MapOverlay] = [:]
        var loggedInvalidOverlays: [String] = []
        /// 마지막으로 diff를 계산한 목록. 같으면 diff를 건너뛴다(Android `requestedOverlays`와 같은 조건, M7 리뷰).
        var requestedOverlays: [MapOverlay]?
        /// M9: 마지막으로 적용한 모양. 바뀐 항목만 다시 설정한다.
        var appliedAppearance: ResolvedMapAppearance?
        /// 지도 하나에 정보창 하나(M6). 텍스트는 dataSource의 title로 바꾸고 invalidate한다.
        let infoWindow = NMFInfoWindow()
        let infoTextSource = NMFInfoWindowDefaultTextSource.data()
        var openedInfoMarkerId: String?
        var openedInfoText: String?
        var onInfoWindowTap: (String) -> Void = { _ in }
        /// dismantle 뒤 늦게 도착한 `.ready`를 막는다.
        var isDismantled = false
        /// M8: 권한 요청·상태 확인용. SDK의 `NMFLocationManager`와 별개로 권한만 다룬다.
        let locationManager = CLLocationManager()
        let authorizationObserver = LocationAuthorizationObserver()
        weak var mapView: NMFMapView?
        var appliedLocationCommandId: Int?
        /// 권한 응답을 기다리는 동안 보류한 모드. 허용되면 적용하고, 거부되면 버린다.
        var pendingTrackingMode: MapLocationTrackingMode?
        /// 권한 창 응답을 기다리는 중인지(Android `isRequestingPermission`과 같은 의미).
        var isRequestingAuthorization = false
        var reportedTrackingMode = MapLocationTrackingMode.none
        var reportedAuthorization: MapLocationAuthorization?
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

// MARK: - Method
extension NaverMapPlatformView.Coordinator {
    /// 현재 권한을 공통 값으로 올린다. 바뀌었을 때만 보낸다.
    func reportAuthorization() {
        let authorization = NaverMapPlatformView.makeAuthorization(self.locationManager.authorizationStatus)
        guard self.reportedAuthorization != authorization else {
            return
        }
        self.reportedAuthorization = authorization
        self.onLocationEvent(.authorizationChanged(authorization))
    }

    /// SDK의 실제 모드를 읽어 바뀌었을 때만 올린다.
    func reportTrackingMode() {
        guard let mapView = self.mapView else {
            return
        }
        let mode = NaverMapPlatformView.makeTrackingMode(mapView.positionMode)
        guard self.reportedTrackingMode != mode else {
            return
        }
        self.reportedTrackingMode = mode
        logger.info("Location(iOS): SDK 모드 \(mode.rawValue)")
        self.onLocationEvent(.trackingModeChanged(mode))
    }

    /// 권한 응답 뒤 보류한 모드를 처리한다.
    func resolvePendingTrackingMode() {
        let authorization = NaverMapPlatformView.makeAuthorization(self.locationManager.authorizationStatus)
        if authorization != .notDetermined {
            self.isRequestingAuthorization = false
        }
        guard let mode = self.pendingTrackingMode, let mapView = self.mapView else {
            return
        }
        switch authorization {
        case .granted:
            self.pendingTrackingMode = nil
            logger.info("Location(iOS): 권한 허용 → 보류한 모드 적용 \(mode.rawValue)")
            mapView.positionMode = NaverMapPlatformView.sdkPositionMode(mode)
            self.reportTrackingMode()
        case .denied:
            self.pendingTrackingMode = nil
            logger.error("Location(iOS): 위치 권한 거부 → 모드 \(mode.rawValue) 적용 안 함")
        case .notDetermined:
            break
        }
    }
}

// MARK: - LocationAuthorizationObserver
/// `CLLocationManagerDelegate`를 Coordinator와 분리한다.
/// `NMFLocationManagerDelegate`와 셀렉터(`locationManager:didUpdateLocations:` 등)가 겹쳐 한 객체에서 둘 다 채택할 수 없다(컴파일 에러, M8).
@MainActor
final class LocationAuthorizationObserver: NSObject {
    // MARK: - Properties
    var onChange: () -> Void = {}
}

// MARK: - CLLocationManagerDelegate
extension LocationAuthorizationObserver: CLLocationManagerDelegate {
    /// CLLocationManager는 만든 스레드(메인)의 런루프에서 delegate를 부른다.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            self.onChange()
        }
    }
}

// MARK: - NMFLocationManagerDelegate
extension NaverMapPlatformView.Coordinator: NMFLocationManagerDelegate {
    nonisolated func locationManager(_ locationManager: NMFLocationManager, didUpdateLocations locations: [Any]) {
        guard let location = locations.last as? CLLocation else {
            return
        }
        let userLocation = MapUserLocation(
            coordinate: MapCoordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            accuracy: location.horizontalAccuracy
        )
        MainActor.assumeIsolated {
            // NMFLocationManager는 앱 공유 싱글턴이다. 현위치를 쓰지 않는 지도에는 올리지 않는다.
            guard let mapView = self.mapView, mapView.positionMode != .disabled else {
                return
            }
            self.onLocationEvent(.locationUpdated(userLocation))
        }
    }

    nonisolated func locationManager(_ locationManager: NMFLocationManager, didFailWithError error: Error) {
        logger.error("Location(iOS): 위치 갱신 실패 \(error.localizedDescription)")
    }
}

// MARK: - NMFMapViewOptionDelegate
extension NaverMapPlatformView.Coordinator: NMFMapViewOptionDelegate {
    func mapViewOptionChanged(_ mapView: NMFMapView) {
        self.reportTrackingMode()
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
        coordinator.onLocationEvent = self.onLocationEvent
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
    /// M12: `clustering`이 있으면 같은 diff를 클러스터러에 반영한다. 모드가 바뀌면 반대쪽을 모두 지우고 다시 올린다(P13).
    func applyMarkers(to mapView: NMFMapView, coordinator: Coordinator) {
        let start = Date()
        if coordinator.appliedClustering != self.clustering {
            Self.switchMarkerMode(to: self.clustering, mapView: mapView, coordinator: coordinator)
        }
        let diff = MapMarkerDiff(applied: coordinator.appliedMarkers, markers: self.markers)
        let diffMs = Self.elapsedMs(since: start)
        guard !diff.isEmpty else {
            // 재평가마다 드는 비용(M12). 많을 때만 남긴다.
            if self.markers.count >= 1000 {
                logger.info("Perf(iOS): 변경 없음 diff \(self.markers.count)개 \(Self.elapsedMs(since: start))ms")
            }
            return
        }
        if let clusterer = coordinator.clusterer {
            Self.applyClusteredMarkers(diff, to: clusterer, coordinator: coordinator, start: start, diffMs: diffMs)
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
        logger.info("Perf(iOS): 마커 적용 \(diff.logDescription(total: coordinator.sdkMarkers.count)) diff \(diffMs)ms 전체 \(Self.elapsedMs(since: start))ms")
    }

    /// 일반 ↔ 클러스터링 전환: 지금 올라간 마커를 모두 지우고 `appliedMarkers`를 비워, 이어지는 diff가 전부 새로 추가하게 한다.
    static func switchMarkerMode(to clustering: MapClustering?, mapView: NMFMapView, coordinator: Coordinator) {
        for marker in coordinator.sdkMarkers.values {
            marker.mapView = nil
        }
        coordinator.sdkMarkers.removeAll()
        coordinator.clusterer?.clear()
        coordinator.clusterer?.mapView = nil
        coordinator.clusterer = nil
        coordinator.clusterKeys.removeAll()
        coordinator.appliedMarkers.removeAll()
        coordinator.appliedClustering = clustering
        guard let clustering else {
            logger.info("Cluster(iOS): 모드 개별 마커")
            return
        }
        // P13·P14: NMCBuilder + leaf 업데이터(캡션·아이콘·탭). 클러스터 마커는 SDK 기본 모양.
        let clusterer: NMCClusterer<MapClusterKey>
        if let minZoom = clustering.minZoom {
            // 인덱싱 줌을 제한하면 계산량이 줄어든다(헤더 문서). 클러스터링 줌 범위 밖은 인덱싱할 필요가 없다.
            let builder = NMCComplexBuilder<MapClusterKey>()
            builder.minClusteringZoom = minZoom
            builder.maxClusteringZoom = clustering.maxZoom
            builder.minIndexingZoom = minZoom
            builder.maxIndexingZoom = clustering.maxZoom
            // Android ComplexBuilder에는 화면 거리 설정이 없어 양쪽 모두 SDK 기본값(70)을 쓴다(M12 리뷰).
            builder.maxScreenDistance = 70.0
            if clustering.screenDistance != 70.0 {
                logger.error("Cluster(iOS): minZoom 모드에서는 screenDistance \(clustering.screenDistance)를 무시하고 70을 쓴다")
            }
            // NMC_DEFAULT_ANIMATION_DURATION(0.3초)과 같은 값.
            builder.animationDuration = clustering.isAnimated ? 0.3 : 0.0
            builder.leafMarkerUpdater = coordinator.leafMarkerUpdater
            clusterer = builder.build()
        } else {
            let builder = NMCBuilder<MapClusterKey>()
            builder.screenDistance = clustering.screenDistance
            builder.maxZoom = clustering.maxZoom
            builder.animate = clustering.isAnimated
            builder.leafMarkerUpdater = coordinator.leafMarkerUpdater
            clusterer = builder.build()
        }
        clusterer.mapView = mapView
        coordinator.clusterer = clusterer
        logger.info("Cluster(iOS): 모드 클러스터링 \(clustering.logDescription)")
    }

    /// 클러스터러에 diff 반영. 갱신은 같은 키를 지우고 다시 넣는다(키 동등성은 id 기준).
    static func applyClusteredMarkers(_ diff: MapMarkerDiff, to clusterer: NMCClusterer<MapClusterKey>, coordinator: Coordinator, start: Date, diffMs: Int) {
        var removedKeys: [MapClusterKey] = []
        for id in diff.removedIds {
            if let key = coordinator.clusterKeys[id] {
                removedKeys.append(key)
            }
            coordinator.clusterKeys[id] = nil
            coordinator.appliedMarkers[id] = nil
        }
        var addedKeys: [MapClusterKey: NSObject] = [:]
        let changed = diff.added + diff.updated.map { $0.new }
        for update in diff.updated {
            if let key = coordinator.clusterKeys[update.new.id] {
                removedKeys.append(key)
            }
        }
        for marker in changed {
            let key = MapClusterKey(marker: marker)
            addedKeys[key] = marker.id as NSString
            coordinator.clusterKeys[marker.id] = key
            coordinator.appliedMarkers[marker.id] = marker
        }
        let description = diff.logDescription(total: coordinator.clusterKeys.count)
        let syncMs = Self.elapsedMs(since: start)
        if !removedKeys.isEmpty {
            clusterer.removeAll(removedKeys)
        }
        // 클러스터러는 백그라운드에서 계산하고 완료 콜백을 준다. 동기 구간과 완료까지를 따로 남긴다.
        clusterer.addAll(addedKeys) {
            logger.info("Perf(iOS): 클러스터 적용 \(description) diff \(diffMs)ms 동기 \(syncMs)ms 완료 \(Self.elapsedMs(since: start))ms")
        }
    }

    static func elapsedMs(since start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000.0).rounded())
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

    /// M9: 바뀐 항목만 SDK에 설정하고, getter로 다시 읽어 로그를 남긴다.
    func applyAppearance(to naverMapView: NMFNaverMapView, coordinator: Coordinator) {
        let appearance = self.appearance
        let old = coordinator.appliedAppearance
        guard old != appearance else {
            return
        }
        coordinator.appliedAppearance = appearance
        let mapView = naverMapView.mapView
        if old?.mapType != appearance.mapType {
            mapView.mapType = Self.sdkMapType(appearance.mapType)
        }
        for group in MapLayerGroup.allCases {
            let isEnabled = appearance.layers.contains(group)
            // 처음 적용할 때는 SDK 기본값(building만 켬)과 상관없이 모두 명시한다.
            if old == nil || old?.layers.contains(group) != isEnabled {
                mapView.setLayerGroup(Self.sdkLayerGroup(group), isEnabled: isEnabled)
            }
        }
        if old?.isNightModeEnabled != appearance.isNightModeEnabled {
            mapView.isNightModeEnabled = appearance.isNightModeEnabled
            // 타일 로딩 중 배경도 야간 모드에 맞춘다(밝은 배경이 번쩍이지 않게).
            mapView.backgroundImage = appearance.isNightModeEnabled ? NMFMapView.defaultBackgroundDarkImage : NMFMapView.defaultBackgroundLightImage
        }
        if old?.isIndoorEnabled != appearance.isIndoorEnabled {
            mapView.isIndoorMapEnabled = appearance.isIndoorEnabled
        }
        if old?.controls != appearance.controls {
            let controls = appearance.controls
            naverMapView.showCompass = controls.isCompassEnabled
            naverMapView.showScaleBar = controls.isScaleBarEnabled
            naverMapView.showZoomControls = controls.isZoomControlEnabled
            naverMapView.showLocationButton = controls.isLocationButtonEnabled
            naverMapView.showIndoorLevelPicker = controls.isIndoorLevelPickerEnabled
        }
        let enabledLayers = MapLayerGroup.allCases.filter { mapView.getLayerGroupEnabled(Self.sdkLayerGroup($0)) }
        let readControls = MapControls(
            isCompassEnabled: naverMapView.showCompass,
            isScaleBarEnabled: naverMapView.showScaleBar,
            isZoomControlEnabled: naverMapView.showZoomControls,
            isLocationButtonEnabled: naverMapView.showLocationButton,
            isIndoorLevelPickerEnabled: naverMapView.showIndoorLevelPicker
        )
        let description = describeAppearance(mapType: Self.makeMapType(mapView.mapType), enabledLayers: enabledLayers, isNightModeEnabled: mapView.isNightModeEnabled, isIndoorEnabled: mapView.isIndoorMapEnabled, controls: readControls)
        logger.info("Style(iOS): 적용 \(description)")
    }

    static func sdkMapType(_ type: MapType) -> NMFMapType {
        switch type {
        case .basic:
            return .basic
        case .navi:
            return .navi
        case .satellite:
            return .satellite
        case .hybrid:
            return .hybrid
        case .terrain:
            return .terrain
        case .naviHybrid:
            return .naviHybrid
        case .none:
            return .none
        }
    }

    static func makeMapType(_ type: NMFMapType) -> MapType {
        switch type {
        case .basic:
            return .basic
        case .navi:
            return .navi
        case .satellite:
            return .satellite
        case .hybrid:
            return .hybrid
        case .terrain:
            return .terrain
        case .naviHybrid:
            return .naviHybrid
        case .none:
            return .none
        @unknown default:
            logger.error("Style(iOS): 알 수 없는 NMFMapType \(type.rawValue) → basic으로 보고")
            return .basic
        }
    }

    static func sdkLayerGroup(_ group: MapLayerGroup) -> String {
        switch group {
        case .building:
            return NMF_LAYER_GROUP_BUILDING
        case .transit:
            return NMF_LAYER_GROUP_TRANSIT
        case .bicycle:
            return NMF_LAYER_GROUP_BICYCLE
        case .traffic:
            return NMF_LAYER_GROUP_TRAFFIC
        case .cadastral:
            return NMF_LAYER_GROUP_CADASTRAL
        case .mountain:
            return NMF_LAYER_GROUP_MOUNTAIN
        }
    }

    /// M8: 권한이 있으면 바로 적용, 미결정이면 요청 후 보류, 거부면 에러 로그만 남긴다(none은 항상 적용).
    func applyLocationCommand(to mapView: NMFMapView, coordinator: Coordinator) {
        guard let command = self.locationCommand, coordinator.appliedLocationCommandId != command.id else {
            return
        }
        coordinator.appliedLocationCommandId = command.id
        coordinator.pendingTrackingMode = nil
        let mode = command.mode
        guard mode != .none else {
            mapView.positionMode = .disabled
            coordinator.reportTrackingMode()
            return
        }
        switch Self.makeAuthorization(coordinator.locationManager.authorizationStatus) {
        case .granted:
            mapView.positionMode = Self.sdkPositionMode(mode)
            // option delegate가 바로 오지 않는 경우에도 상태를 맞춘다(중복은 reportTrackingMode가 거른다).
            coordinator.reportTrackingMode()
        case .notDetermined:
            // 권한 창이 떠 있는 동안 다시 불러도 시스템이 무시한다(Android와 같은 로그를 위해 보류 모드만 바꾼다).
            coordinator.pendingTrackingMode = mode
            if coordinator.isRequestingAuthorization {
                logger.info("Location(iOS): 권한 응답 대기 중 → 보류 모드만 변경 \(mode.rawValue)")
            } else {
                coordinator.isRequestingAuthorization = true
                logger.info("Location(iOS): 권한 요청 (보류 모드 \(mode.rawValue))")
                coordinator.locationManager.requestWhenInUseAuthorization()
            }
        case .denied:
            logger.error("Location(iOS): 위치 권한 거부 상태 → 모드 \(mode.rawValue) 적용 안 함")
        }
    }

    static func sdkPositionMode(_ mode: MapLocationTrackingMode) -> NMFMyPositionMode {
        switch mode {
        case .none:
            return .disabled
        case .noFollow:
            return .normal
        case .follow:
            return .direction
        case .face:
            return .compass
        }
    }

    static func makeTrackingMode(_ mode: NMFMyPositionMode) -> MapLocationTrackingMode {
        switch mode {
        case .normal:
            return .noFollow
        case .direction:
            return .follow
        case .compass:
            return .face
        default:
            return .none
        }
    }

    static func makeAuthorization(_ status: CLAuthorizationStatus) -> MapLocationAuthorization {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            return .granted
        case .denied, .restricted:
            return .denied
        default:
            return .notDetermined
        }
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
    let locationCommand: MapLocationCommand?
    let markers: [MapMarker]
    let clustering: MapClustering?
    let overlays: [MapOverlay]
    let appearance: ResolvedMapAppearance
    let selectedMarkerId: String?
    let onCameraEvent: (MapCameraEvent) -> Void
    let onLocationEvent: (MapLocationEvent) -> Void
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
