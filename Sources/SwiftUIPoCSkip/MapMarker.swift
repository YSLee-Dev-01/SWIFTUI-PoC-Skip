import Foundation

/// 마커 아이콘 (M6).
///
/// iOS `iconTintColor` / Android `setIconTintColor`는 아이콘 색에 **가산 혼합**된다(헤더 문서). 그래서 정확한 색은
/// SDK 검정 아이콘에 틴트를 준다(`tinted`). 기본 아이콘(초록)에 틴트를 주면 색이 섞인다(M5 관찰).
enum MapMarkerIcon: Equatable {
    /// SDK 기본(초록) 아이콘. `tint`는 쓰지 않는다.
    case sdkDefault
    /// SDK 검정 아이콘 + `tint` → 지정색 그대로.
    case tinted
    /// 공통 `Resources/Module.xcassets`의 이미지 이름. `tint`는 쓰지 않는다.
    case asset(String)

    // MARK: - Properties
    var logDescription: String {
        switch self {
        case .sdkDefault:
            return "sdkDefault"
        case .tinted:
            return "tinted"
        case .asset(let name):
            return "asset(\(name))"
        }
    }
}

/// 지도 마커 공통 모델 (SDK 타입 `NMFMarker` / `Marker`의 공통 표현, M5).
struct MapMarker: Identifiable, Equatable {
    /// 마커 식별자. diff와 탭 콜백의 기준이므로 목록 안에서 고유해야 한다(중복이면 첫 항목만 쓰고 나머지는 무시한다).
    let id: String
    var coordinate: MapCoordinate
    var caption: String
    /// 아이콘 틴트 색 0xRRGGBB (M5 결정 2: Skip `Color` 변환에 의존하지 않는다). `icon == .tinted`일 때만 쓴다.
    var tint: Int
    var icon: MapMarkerIcon = .tinted
    /// 정보창 텍스트. nil이면 `caption`을 보여 준다(M6).
    var infoText: String? = nil

    /// 정보창에 표시할 텍스트.
    var infoWindowText: String {
        self.infoText ?? self.caption
    }

    // MARK: - Properties
    var red: Int {
        (self.tint >> 16) & 0xFF
    }

    var green: Int {
        (self.tint >> 8) & 0xFF
    }

    var blue: Int {
        self.tint & 0xFF
    }
}

/// 바뀐 마커 한 건(이전 값 → 새 값).
struct MapMarkerUpdate {
    let old: MapMarker
    let new: MapMarker
}

/// 이전에 적용한 마커와 새 목록의 차이(P4: id 기준 diff). 양 플랫폼이 같은 계산을 쓴다.
struct MapMarkerDiff {
    // MARK: - Properties
    var removedIds: [String] = []
    var added: [MapMarker] = []
    var updated: [MapMarkerUpdate] = []

    var isEmpty: Bool {
        self.removedIds.isEmpty && self.added.isEmpty && self.updated.isEmpty
    }

    // MARK: - Init
    /// `applied`: 플랫폼이 마지막으로 지도에 적용한 마커(id → 값). `markers`: 새 목록.
    init(applied: [String: MapMarker], markers: [MapMarker]) {
        var newIds = Set<String>()
        for marker in markers {
            // 중복 id는 처음 것만 쓴다(같은 id로 마커가 두 번 만들어져 하나가 지도에 남는 것을 막는다).
            if newIds.contains(marker.id) {
                logger.error("Marker: 중복 id \(marker.id) 무시")
                continue
            }
            newIds.insert(marker.id)
            if let old = applied[marker.id] {
                if old != marker {
                    self.updated.append(MapMarkerUpdate(old: old, new: marker))
                }
            } else {
                self.added.append(marker)
            }
        }
        for id in applied.keys where !newIds.contains(id) {
            self.removedIds.append(id)
        }
    }

    // MARK: - Method
    func logDescription(total: Int) -> String {
        "생성 \(self.added.count) / 삭제 \(self.removedIds.count) / 갱신 \(self.updated.count) / 총 \(total)"
    }
}
