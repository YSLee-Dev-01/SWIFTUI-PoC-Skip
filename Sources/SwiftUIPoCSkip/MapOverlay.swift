import Foundation

/// 색 + 알파 (M7). Kotlin `Int`(32bit)에서는 0xAARRGGBB 리터럴이 넘치므로 알파를 따로 둔다.
struct MapColor: Equatable {
    /// 0xRRGGBB
    var rgb: Int
    /// 0.0 ~ 1.0
    var alpha: Double = 1.0

    // MARK: - Properties
    static let clear = MapColor(rgb: 0x000000, alpha: 0.0)

    var red: Int {
        (self.rgb >> 16) & 0xFF
    }

    var green: Int {
        (self.rgb >> 8) & 0xFF
    }

    var blue: Int {
        self.rgb & 0xFF
    }

    /// 0 ~ 255
    var alpha255: Int {
        Int((min(max(self.alpha, 0.0), 1.0) * 255.0).rounded())
    }
}

/// 오버레이 종류 (M7).
enum MapOverlayKind: String {
    case polyline
    case polygon
    case circle
    /// 경로선(iOS `NMFPath` / Android `PathOverlay`). 진척률로 지나온 부분을 다른 색으로 그린다.
    case path
}

/// 지도 오버레이 공통 모델 (M7). 종류별로 쓰는 필드만 사용한다(M7 결정 2: 평평한 struct).
///
/// - 두께·점선 단위는 pt(= Android dp). 플랫폼이 px로 바꾼다.
/// - 원은 `coordinates[0]`이 중심, `radius`(m)가 반경이다.
struct MapOverlay: Identifiable, Equatable {
    // MARK: - Properties
    let id: String
    var kind: MapOverlayKind
    var coordinates: [MapCoordinate]
    /// 원 반경(m).
    var radius: Double = 0.0
    var strokeColor: MapColor = MapColor(rgb: 0x000000)
    var strokeWidth: Double = 3.0
    /// 폴리곤·원 채우기.
    var fillColor: MapColor = MapColor.clear
    /// 점선(폴리라인, 폴리곤 테두리). 둘 다 0이면 실선.
    var dash: Double = 0.0
    var gap: Double = 0.0
    /// 경로선 진척률 -1 ~ 1 (양 SDK 공통 의미).
    var progress: Double = 0.0
    /// 경로선의 지나온 부분 색.
    var passedColor: MapColor = MapColor(rgb: 0x9E9E9E)

    /// SDK에 넘기면 안 되는 형상이면 이유를 돌려준다. SDK마다 처리 방식이 달라(iOS 팩토리 nil / Android 예외 — M7) 공통에서 막는다.
    var validationError: String? {
        let hasBadCoordinate = self.coordinates.contains { coordinate in
            !coordinate.latitude.isFinite || !coordinate.longitude.isFinite || abs(coordinate.latitude) > 90.0 || abs(coordinate.longitude) > 180.0
        }
        if hasBadCoordinate {
            return "좌표 범위 오류"
        }
        if self.dash > 0.0 && !(self.gap.isFinite && self.gap > 0.0) {
            return "점선 gap \(self.gap)(dash가 있으면 0보다 커야 함)"
        }
        switch self.kind {
        case .polyline, .path:
            return self.coordinates.count < 2 ? "좌표 \(self.coordinates.count)개(2개 이상 필요)" : nil
        case .polygon:
            return self.coordinates.count < 3 ? "좌표 \(self.coordinates.count)개(3개 이상 필요)" : nil
        case .circle:
            if self.coordinates.isEmpty {
                return "중심 좌표 없음"
            }
            return self.radius.isFinite && self.radius > 0.0 ? nil : "반경 \(self.radius)"
        }
    }

    /// 형상(좌표·반경)이 같은지. 다르면 형상을 다시 설정한다.
    func hasSameGeometry(as other: MapOverlay) -> Bool {
        self.coordinates == other.coordinates && self.radius == other.radius
    }

    /// 스타일이 같은지. 다르면 스타일을 다시 설정한다.
    func hasSameStyle(as other: MapOverlay) -> Bool {
        self.strokeColor == other.strokeColor
            && self.strokeWidth == other.strokeWidth
            && self.fillColor == other.fillColor
            && self.dash == other.dash
            && self.gap == other.gap
            && self.progress == other.progress
            && self.passedColor == other.passedColor
    }
}

/// 바뀐 오버레이 한 건.
struct MapOverlayUpdate {
    let old: MapOverlay
    let new: MapOverlay

    // MARK: - Properties
    var isGeometryChanged: Bool {
        !self.old.hasSameGeometry(as: self.new)
    }

    var isStyleChanged: Bool {
        !self.old.hasSameStyle(as: self.new)
    }
}

/// 이전에 적용한 오버레이와 새 목록의 차이(id 기준, M5 `MapMarkerDiff`와 같은 규칙).
///
/// - 종류(kind)가 바뀌면 SDK 타입이 달라지므로 삭제 + 생성으로 처리한다.
/// - 잘못된 형상은 목록에 없는 것으로 보고(이미 있던 것은 삭제) `invalid`에 모은다.
struct MapOverlayDiff {
    // MARK: - Properties
    var removedIds: [String] = []
    var added: [MapOverlay] = []
    var updated: [MapOverlayUpdate] = []
    var invalid: [String] = []

    var isEmpty: Bool {
        self.removedIds.isEmpty && self.added.isEmpty && self.updated.isEmpty
    }

    // MARK: - Init
    init(applied: [String: MapOverlay], overlays: [MapOverlay]) {
        var newIds = Set<String>()
        for overlay in overlays {
            if newIds.contains(overlay.id) {
                // 즉시 로그하지 않고 invalid로 모아, 플랫폼이 바뀌었을 때만 한 번 로그한다(M7 리뷰).
                self.invalid.append("\(overlay.id): 중복 id")
                continue
            }
            if let error = overlay.validationError {
                self.invalid.append("\(overlay.id): \(error)")
                continue
            }
            newIds.insert(overlay.id)
            if let old = applied[overlay.id] {
                if old.kind != overlay.kind {
                    self.removedIds.append(overlay.id)
                    self.added.append(overlay)
                } else if old != overlay {
                    self.updated.append(MapOverlayUpdate(old: old, new: overlay))
                }
            } else {
                self.added.append(overlay)
            }
        }
        for id in applied.keys where !newIds.contains(id) {
            self.removedIds.append(id)
        }
    }

    // MARK: - Method
    func logDescription(total: Int) -> String {
        let geometry = self.updated.filter { $0.isGeometryChanged }.count
        let style = self.updated.filter { $0.isStyleChanged }.count
        return "생성 \(self.added.count) / 삭제 \(self.removedIds.count) / 갱신 \(self.updated.count)(형상 \(geometry), 스타일 \(style)) / 총 \(total)"
    }
}
