import Foundation

/// 지도 유형 (M9). iOS `NMFMapType` ↔ Android `NaverMap.MapType`.
enum MapType: String, CaseIterable, Identifiable {
    case basic
    case navi
    case satellite
    case hybrid
    case terrain
    case naviHybrid
    /// 배경 지도 없이 오버레이만 그린다.
    case none

    // MARK: - Properties
    var id: String {
        self.rawValue
    }
}

/// 레이어 그룹 (M9). iOS `NMF_LAYER_GROUP_*` ↔ Android `NaverMap.LAYER_GROUP_*`.
/// SDK 문자열 값은 플랫폼 구현이 상수로 바꾼다(공통 레이어는 SDK 상수를 모른다).
enum MapLayerGroup: String, CaseIterable, Identifiable {
    case building
    case transit
    case bicycle
    case traffic
    case cadastral
    case mountain

    // MARK: - Properties
    var id: String {
        self.rawValue
    }
}

/// 야간 모드 (M9). `system`이면 SwiftUI `colorScheme`(시스템 다크 모드)을 따른다.
/// SDK는 야간 모드를 지원하지 않는 지도 유형에서는 켜도 변화가 없다고 문서화한다.
enum MapNightMode: String, CaseIterable, Identifiable {
    case off
    case on
    case system

    // MARK: - Properties
    var id: String {
        self.rawValue
    }
}

/// SDK 기본 UI 컨트롤 (M9). 공통 기본값은 모두 끔이다(SDK 기본값이 플랫폼마다 다르다).
struct MapControls: Equatable {
    // MARK: - Properties
    var isCompassEnabled = false
    var isScaleBarEnabled = false
    var isZoomControlEnabled = false
    var isLocationButtonEnabled = false
    var isIndoorLevelPickerEnabled = false

    static let all = MapControls(isCompassEnabled: true, isScaleBarEnabled: true, isZoomControlEnabled: true, isLocationButtonEnabled: true, isIndoorLevelPickerEnabled: true)

    /// 로그 비교용 문자열.
    var logDescription: String {
        var names: [String] = []
        if self.isCompassEnabled {
            names.append("compass")
        }
        if self.isScaleBarEnabled {
            names.append("scale")
        }
        if self.isZoomControlEnabled {
            names.append("zoom")
        }
        if self.isLocationButtonEnabled {
            names.append("location")
        }
        if self.isIndoorLevelPickerEnabled {
            names.append("indoor")
        }
        return names.isEmpty ? "-" : names.joined(separator: ",")
    }
}

/// 지도 모양 설정 (M9). `NaverMapView(appearance:)`로 값으로 넘기고, 플랫폼은 바뀐 항목만 다시 설정한다.
struct MapAppearance: Equatable {
    var mapType = MapType.basic
    /// 켤 레이어. SDK 기본은 building만 켜져 있다.
    var layers: Set<MapLayerGroup> = [.building]
    var nightMode = MapNightMode.off
    var isIndoorEnabled = false
    var controls = MapControls()

    // MARK: - Method
    /// `colorScheme`을 반영해 실제로 SDK에 넘길 야간 모드 여부.
    func isNightModeEnabled(isDarkScheme: Bool) -> Bool {
        switch self.nightMode {
        case .off:
            return false
        case .on:
            return true
        case .system:
            return isDarkScheme
        }
    }
}

/// 플랫폼에 넘기는 결정된 모양 값(야간 모드가 Bool로 확정됨).
struct ResolvedMapAppearance: Equatable {
    var mapType: MapType
    var layers: Set<MapLayerGroup>
    var isNightModeEnabled: Bool
    var isIndoorEnabled: Bool
    var controls: MapControls

    // MARK: - Init
    init(_ appearance: MapAppearance, isDarkScheme: Bool) {
        self.mapType = appearance.mapType
        self.layers = appearance.layers
        self.isNightModeEnabled = appearance.isNightModeEnabled(isDarkScheme: isDarkScheme)
        self.isIndoorEnabled = appearance.isIndoorEnabled
        self.controls = appearance.controls
    }
}

/// 플랫폼이 SDK getter로 다시 읽은 값으로 만드는 로그 문자열. 레이어는 정렬해 양쪽 순서를 맞춘다.
func describeAppearance(mapType: MapType, enabledLayers: [MapLayerGroup], isNightModeEnabled: Bool, isIndoorEnabled: Bool, controls: MapControls) -> String {
    let layers = enabledLayers.map { $0.rawValue }.sorted()
    let layerText = layers.isEmpty ? "-" : layers.joined(separator: ",")
    return "type=\(mapType.rawValue) layers=\(layerText) night=\(isNightModeEnabled) indoor=\(isIndoorEnabled) controls=\(controls.logDescription)"
}
