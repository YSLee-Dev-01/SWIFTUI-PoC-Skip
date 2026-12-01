import Foundation

/// 로컬 DB에 저장하는 장소 (D1). SkipSQL 타입과 무관한 공통 모델이다.
struct Place: Equatable {
    /// DB가 부여하는 id. 저장 전에는 nil.
    var id: Int64?
    var name: String
    var coordinate: MapCoordinate
    /// 스키마 v2에서 추가한 컬럼. v1 시절 행은 nil.
    var memo: String?
    var createdAt: Date
}
