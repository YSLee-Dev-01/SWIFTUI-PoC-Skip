import Foundation
import Observation

/// 네이버 지도 공통 상태 (CLAUDE.md 5절: `NaverMapView` ↔ `NaverMapState`).
///
/// M3: Swift → 지도 카메라 명령. `move`/`zoom`을 호출하면 번호(id)가 붙은 `MapCameraCommand`가 만들어지고,
/// 플랫폼 구현이 id가 바뀔 때만 한 번 적용한다(토큰 패턴, P3).
/// M4(지도 → Swift: 현재 카메라 반영)도 이 객체에 붙인다.
@Observable
final class NaverMapState {
    // MARK: - Properties
    /// 지도가 처음 만들어질 때 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    private(set) var cameraCommand: MapCameraCommand?

    // MARK: - Init
    init(initialCamera: MapCamera = MapCamera.seoulCityHall) {
        self.initialCamera = initialCamera
    }

    // MARK: - Method
    func move(to camera: MapCamera, animation: MapCameraAnimation = .easing, duration: Double = 1.0) {
        self.send(MapCameraMove.moveTo(camera), animation: animation, duration: duration)
    }

    func zoom(by delta: Double, animation: MapCameraAnimation = .easing, duration: Double = 0.3) {
        self.send(MapCameraMove.zoomBy(delta), animation: animation, duration: duration)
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
