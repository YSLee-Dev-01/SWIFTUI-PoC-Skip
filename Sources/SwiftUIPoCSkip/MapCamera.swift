import Foundation

/// 위경도 좌표 (SDK 타입 `NMGLatLng` / `LatLng`의 공통 표현).
struct MapCoordinate: Equatable {
    var latitude: Double
    var longitude: Double
}

/// 카메라 위치 (중심 좌표 + 줌).
struct MapCamera: Equatable {
    var target: MapCoordinate
    var zoom: Double

    // MARK: - Properties
    /// 양 플랫폼 공통 기본 카메라. M1에서 SDK 기본 위치가 iOS(정자동)와 Android(서울시청)로 달라 명시한다.
    static let seoulCityHall = MapCamera(target: MapCoordinate(latitude: 37.5666, longitude: 126.9784), zoom: 14.0)
}

/// 카메라 이동 애니메이션.
///
/// `easing`: Android `CameraAnimation.Easing`(부드럽게 가감속). iOS에는 가감속(in-out)이 없어 `.easeIn`(가속)으로 대응한다(M3).
enum MapCameraAnimation: String, CaseIterable, Identifiable {
    case none
    case linear
    case easing
    case fly

    // MARK: - Properties
    var id: String {
        self.rawValue
    }
}

/// 카메라 이동 종류.
enum MapCameraMove: Equatable {
    case moveTo(MapCamera)
    case zoomBy(Double)

    // MARK: - Properties
    /// 로그용 문자열. Kotlin에서는 연관값 enum의 `String(describing:)`이 `MoveToCase@cf8c469`처럼 찍혀서 직접 만든다(M3).
    var logDescription: String {
        switch self {
        case .moveTo(let camera):
            return "moveTo(\(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom)))"
        case .zoomBy(let delta):
            return "zoomBy(\(delta))"
        }
    }
}

/// 1회성 카메라 명령. 플랫폼 구현은 마지막으로 적용한 `id`와 다를 때만 적용한다(토큰 패턴, P3).
struct MapCameraCommand: Equatable {
    let id: Int
    let move: MapCameraMove
    let animation: MapCameraAnimation
    /// 초 단위. 0이면 애니메이션 없이 이동한다(양쪽 SDK 가이드 3-2).
    let duration: Double
}

/// 로그 비교용 카메라 문자열 (좌표 소수 5자리, 줌 소수 2자리).
func describeCamera(latitude: Double, longitude: Double, zoom: Double) -> String {
    let lat = (latitude * 100000.0).rounded() / 100000.0
    let lng = (longitude * 100000.0).rounded() / 100000.0
    let z = (zoom * 100.0).rounded() / 100.0
    return "lat=\(lat) lng=\(lng) zoom=\(z)"
}
