import Foundation
import Observation

/// 네이버 지도 공통 상태 (CLAUDE.md 5절: `NaverMapView` ↔ `NaverMapState`).
///
/// - M3 Swift → 지도: `move`/`zoom`을 호출하면 번호(id)가 붙은 `MapCameraCommand`가 만들어지고,
///   플랫폼 구현이 id가 바뀔 때만 한 번 적용한다(토큰 패턴, P3).
/// - M4 지도 → Swift: 플랫폼이 올린 `MapCameraEvent`를 `handle(_:)`로 받아 현재 카메라를 반영한다.
///   `camera`는 이동이 끝났을 때(idle)만, `liveCamera`는 움직이는 동안 매번 바뀐다.
@Observable
final class NaverMapState {
    // MARK: - Properties
    /// 지도가 처음 만들어질 때 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    private(set) var cameraCommand: MapCameraCommand?
    /// 지도가 만들어져 명령을 받을 수 있는지. `false`일 때 보낸 명령은 지도 생성 시 재생하지 않는다(M3).
    private(set) var isMapReady = false
    /// 마지막으로 이동이 끝난(idle) 카메라.
    private(set) var camera: MapCamera
    /// 움직이는 동안 매번 갱신되는 카메라. 프레임마다 바뀔 수 있으므로 무거운 뷰에서 읽지 않는다.
    private(set) var liveCamera: MapCamera
    private(set) var isMoving = false
    private(set) var lastChangeReason: MapCameraChangeReason?
    /// 마지막 idle 시점의 콘텐츠 영역(패딩 제외).
    private(set) var visibleBounds: MapBounds?
    /// 검증용: 받은 `changing` 이벤트 수.
    private(set) var changeEventCount = 0
    /// M8: 현위치 모드 명령(토큰). 실제 모드는 `locationTrackingMode`로 받는다.
    private(set) var locationCommand: MapLocationCommand?
    /// SDK가 보고한 실제 현위치 모드.
    private(set) var locationTrackingMode = MapLocationTrackingMode.none
    private(set) var locationAuthorization = MapLocationAuthorization.notDetermined
    /// 마지막으로 받은 사용자 위치. 위치가 바뀔 때마다 갱신되므로 무거운 뷰에서 읽지 않는다.
    private(set) var userLocation: MapUserLocation?
    /// 검증용: 받은 위치 갱신 수.
    private(set) var locationUpdateCount = 0
    /// M10: 마지막 idle 카메라. 지도가 다시 만들어질 때(Android 탭 전환, push/pop 재생성) 복원에 쓴다.
    /// 관찰하지 않는 값이라 body에서 읽어도 재평가를 일으키지 않는다.
    @ObservationIgnored private var restorableCamera: MapCamera?

    /// 지도를 만들 때 쓸 카메라. 이전 지도의 마지막 idle 카메라가 있으면 그것, 없으면 `initialCamera`.
    var creationCamera: MapCamera {
        self.restorableCamera ?? self.initialCamera
    }

    // MARK: - Init
    init(initialCamera: MapCamera = MapCamera.seoulCityHall) {
        self.initialCamera = initialCamera
        self.camera = initialCamera
        self.liveCamera = initialCamera
    }

    // MARK: - Method
    func move(to camera: MapCamera, animation: MapCameraAnimation = .easing, duration: Double = 1.0) {
        self.send(MapCameraMove.moveTo(camera), animation: animation, duration: duration)
    }

    func zoom(by delta: Double, animation: MapCameraAnimation = .easing, duration: Double = 0.3) {
        self.send(MapCameraMove.zoomBy(delta), animation: animation, duration: duration)
    }

    /// 현위치 모드를 요청한다(M8). 권한이 없으면 플랫폼이 먼저 권한을 요청하고, 허용된 뒤에 적용한다.
    func setLocationTracking(_ mode: MapLocationTrackingMode) {
        let nextId = (self.locationCommand?.id ?? 0) + 1
        self.locationCommand = MapLocationCommand(id: nextId, mode: mode)
        logger.info("Location: 명령 id=\(nextId) mode=\(mode.rawValue)")
    }

    /// 플랫폼 지도 구현이 호출한다(M8). 메인 스레드 전제.
    func handleLocation(_ event: MapLocationEvent) {
        switch event {
        case .authorizationChanged(let authorization):
            guard self.locationAuthorization != authorization else {
                return
            }
            self.locationAuthorization = authorization
            logger.info("Location: 권한 \(authorization.rawValue)")
        case .trackingModeChanged(let mode):
            guard self.locationTrackingMode != mode else {
                return
            }
            self.locationTrackingMode = mode
            logger.info("Location: 모드 \(mode.rawValue)")
        case .locationUpdated(let location):
            self.locationUpdateCount += 1
            // 위치가 바뀔 때만 로그를 남긴다(같은 위치 반복 갱신은 개수만 센다).
            if self.userLocation?.coordinate != location.coordinate {
                // iOS OSLog는 Double 보간을 %f(37.497900)로 찍는다 → 문자열을 먼저 만들어 Android 로그와 맞춘다.
                let description = "\(describeCamera(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, zoom: 0.0)) accuracy=\(Int(location.accuracy))"
                logger.info("Location: 위치 \(description) 누적=\(self.locationUpdateCount)")
            }
            self.userLocation = location
        }
    }

    /// 플랫폼 지도 구현이 호출한다. 메인 스레드에서 불린다고 전제한다(양쪽 SDK 콜백은 메인 스레드).
    func handle(_ event: MapCameraEvent) {
        switch event {
        case .ready(let camera):
            self.isMapReady = true
            self.camera = camera
            self.liveCamera = camera
            logger.info("Camera: 지도 준비 \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
        case .changing(let camera, let reason, let animated):
            self.changeEventCount += 1
            self.liveCamera = camera
            // 프레임마다 로그를 남기지 않는다. 움직임이 시작되거나 원인이 바뀔 때만.
            if !self.isMoving || self.lastChangeReason != reason {
                logger.info("Camera: 변경 시작 reason=\(reason.rawValue) animated=\(animated) 누적 이벤트=\(self.changeEventCount)")
            }
            self.isMoving = true
            self.lastChangeReason = reason
        case .idle(let camera, let bounds):
            self.isMoving = false
            self.camera = camera
            self.liveCamera = camera
            self.visibleBounds = bounds
            self.restorableCamera = camera
            let reason = self.lastChangeReason?.rawValue ?? "-"
            logger.info("Camera: idle reason=\(reason) \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom)) 누적 이벤트=\(self.changeEventCount)")
        case .destroyed:
            // 해제 구간에 보낸 명령은 새 지도에 재생되지 않으므로 ready를 내린다(M4 리뷰).
            self.isMapReady = false
            // 이동 도중 해제돼도 다음 지도가 마지막으로 보인 위치에서 시작하게 한다(M10 리뷰).
            self.restorableCamera = self.liveCamera
            self.isMoving = false
            // 새 지도는 현위치 모드 none으로 시작한다(명령은 재생하지 않는다, M8).
            self.locationTrackingMode = .none
            self.userLocation = nil
            logger.info("Camera: 지도 해제")
        }
    }
}

// MARK: - Method
private extension NaverMapState {
    func send(_ move: MapCameraMove, animation: MapCameraAnimation, duration: Double) {
        let nextId = (self.cameraCommand?.id ?? 0) + 1
        self.cameraCommand = MapCameraCommand(id: nextId, move: move, animation: animation, duration: duration)
        logger.info("Camera: 명령 id=\(nextId) \(move.logDescription) animation=\(animation.rawValue) duration=\(duration)")
    }
}
