import Foundation

/// 현위치 추적 모드 (M8).
///
/// iOS `NMFMyPositionMode`(disabled / normal / direction / compass) ↔ Android `LocationTrackingMode`(None / NoFollow / Follow / Face).
/// `follow`·`face`에서 API나 제스처로 지도를 움직이면 SDK가 스스로 `noFollow`로 바꾼다(양쪽 헤더·레퍼런스).
enum MapLocationTrackingMode: String, CaseIterable, Identifiable {
    case none
    case noFollow
    case follow
    case face

    // MARK: - Properties
    var id: String {
        self.rawValue
    }
}

/// 위치 권한 상태 (M8). 사용 중 권한만 다룬다.
///
/// Android는 요청하기 전에 "미결정"과 "거부"를 구분할 수 없다. 그래서 허용이 아니면 요청 결과가 나올 때까지 `notDetermined`로 둔다.
enum MapLocationAuthorization: String {
    case notDetermined
    case denied
    case granted
}

/// SDK가 받은 사용자 위치.
struct MapUserLocation: Equatable {
    var coordinate: MapCoordinate
    /// 수평 정확도(m).
    var accuracy: Double
}

/// 1회성 현위치 모드 명령. 플랫폼 구현은 마지막으로 적용한 `id`와 다를 때만 적용한다(카메라 명령과 같은 토큰 패턴, P3).
struct MapLocationCommand: Equatable {
    let id: Int
    let mode: MapLocationTrackingMode
}

/// 플랫폼 지도 → 공통 상태로 올리는 현위치 이벤트 (M8).
enum MapLocationEvent {
    case authorizationChanged(MapLocationAuthorization)
    /// SDK의 실제 모드가 바뀌었다(명령 적용, 제스처·API 이동으로 인한 자동 전환 모두).
    case trackingModeChanged(MapLocationTrackingMode)
    case locationUpdated(MapUserLocation)
}
