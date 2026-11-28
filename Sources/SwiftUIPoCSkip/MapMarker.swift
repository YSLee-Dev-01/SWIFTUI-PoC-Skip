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
    /// Skip(Kotlin)은 struct 프로퍼티를 읽을 때마다 컬렉션을 공유 복사(`sref`)하고, 다음 쓰기에서 저장소 전체를 복사한다.
    /// 그래서 `self.added.append`를 반복하면 O(n²)이 된다(M12 실측: 5,000개 diff 470ms) → 지역 변수에 모은 뒤 한 번 대입한다.
    /// 또 Skip `Set.insert`는 내부에서 `indexOf`로 선형 탐색한다(skip-lib `Set.kt`) → 본 id는 `Dictionary`로 기록한다.
    init(applied: [String: MapMarker], markers: [MapMarker]) {
        var newIds: [String: Bool] = [:]
        var added: [MapMarker] = []
        var updated: [MapMarkerUpdate] = []
        var removedIds: [String] = []
        for marker in markers {
            // 중복 id는 처음 것만 쓴다(같은 id로 마커가 두 번 만들어져 하나가 지도에 남는 것을 막는다).
            if newIds[marker.id] != nil {
                logger.error("Marker: 중복 id \(marker.id) 무시")
                continue
            }
            newIds[marker.id] = true
            if let old = applied[marker.id] {
                if old != marker {
                    updated.append(MapMarkerUpdate(old: old, new: marker))
                }
            } else {
                added.append(marker)
            }
        }
        for id in applied.keys where newIds[id] == nil {
            removedIds.append(id)
        }
        self.added = added
        self.updated = updated
        self.removedIds = removedIds
    }

    // MARK: - Method
    func logDescription(total: Int) -> String {
        "생성 \(self.added.count) / 삭제 \(self.removedIds.count) / 갱신 \(self.updated.count) / 총 \(total)"
    }
}

/// SDK 클러스터러 설정(M12). `NaverMapView(clustering:)`에 넘기면 마커를 개별 오버레이 대신 클러스터러에 넣는다.
struct MapClustering: Equatable {
    /// 이 화면 거리(pt/dp)보다 가까운 마커를 하나로 묶는다. SDK 기본값 70.
    var screenDistance = 70.0
    /// 이 줌보다 크게 확대하면 묶지 않는다.
    var maxZoom = 16
    /// 펼침·합침 애니메이션.
    var isAnimated = true
    /// 값이 있으면 클러스터링·인덱싱 줌을 `minZoom...maxZoom`으로 제한한다(SDK ComplexBuilder).
    /// 기본(nil)은 SDK가 줌 0~20을 모두 인덱싱한다. iOS는 5,000개 인덱싱에 수십 초가 걸려(M12 실측) 범위를 줄이는 옵션을 둔다.
    /// Android ComplexBuilder에는 화면 거리 설정이 없어, 이 모드에서는 양 플랫폼 모두 `screenDistance`를 무시하고 SDK 기본값(70)을 쓴다(M12 리뷰: 결과를 맞춘다).
    var minZoom: Int? = nil

    // MARK: - Properties
    var logDescription: String {
        "distance=\(self.screenDistance) zoom=\(self.minZoom.map { String($0) } ?? "기본")~\(self.maxZoom) animate=\(self.isAnimated)"
    }
}

// MARK: - Sample (M12)
extension MapMarker {
    /// 성능 측정용 마커 `count`개. 서울 도심(위도 37.45~37.65, 경도 126.85~127.10)에 R2 저불일치 수열로 고르게 뿌린다.
    /// 난수를 쓰지 않으므로 iOS·Android 좌표가 같다. `tint`는 `tintSeed`로 바꿔 전체 갱신을 만든다.
    static func samples(count: Int, tintSeed: Int = 0) -> [MapMarker] {
        let palette = [0xE53935, 0x1E88E5, 0x43A047, 0xFB8C00, 0x8E24AA]
        var markers: [MapMarker] = []
        for index in 0..<count {
            let first = Double(index) * 0.7548776662466927
            let second = Double(index) * 0.5698402909980532
            let latitude = 37.45 + 0.20 * (first - Double(Int(first)))
            let longitude = 126.85 + 0.25 * (second - Double(Int(second)))
            let tint = palette[(index + tintSeed) % palette.count]
            markers.append(MapMarker(id: "p\(index)", coordinate: MapCoordinate(latitude: latitude, longitude: longitude), caption: "", tint: tint))
        }
        return markers
    }
}
