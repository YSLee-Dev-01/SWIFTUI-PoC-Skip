import Foundation

/// 지도 마커 공통 모델 (SDK 타입 `NMFMarker` / `Marker`의 공통 표현, M5).
struct MapMarker: Identifiable, Equatable {
    /// 마커 식별자. diff와 탭 콜백의 기준이므로 목록 안에서 고유해야 한다(중복이면 첫 항목만 쓰고 나머지는 무시한다).
    let id: String
    var coordinate: MapCoordinate
    var caption: String
    /// 아이콘 틴트 색 0xRRGGBB (M5 결정 2: Skip `Color` 변환에 의존하지 않는다).
    var tint: Int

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
