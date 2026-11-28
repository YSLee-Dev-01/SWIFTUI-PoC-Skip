import Foundation

/// 지도 SDK 뷰의 생성·해제 수를 센다(M11 누수 확인용).
/// 플랫폼 구현이 지도를 만들 때 `created`, 해제할 때 `released`를 부르고, SDK 객체가 실제로 사라졌는지는 `reportDeallocation`으로 남긴다.
@MainActor
enum MapInstanceTracker {
    // MARK: - Properties
    static private(set) var liveCount = 0
    static private(set) var createdCount = 0
    /// 해제 후 weak 참조가 비지 않은(메모리에 남은) 횟수.
    static private(set) var retainedCount = 0

    // MARK: - Method
    static func created(platform: String) {
        self.liveCount += 1
        self.createdCount += 1
        logger.info("Lifecycle(\(platform)): 지도 생성 live=\(self.liveCount) total=\(self.createdCount)")
    }

    static func released(platform: String) {
        self.liveCount -= 1
        logger.info("Lifecycle(\(platform)): 지도 해제 live=\(self.liveCount) total=\(self.createdCount)")
    }

    /// `isDeallocated`: 해제하고 일정 시간이 지난 뒤 SDK 뷰의 weak 참조가 비었는지.
    static func reportDeallocation(platform: String, isDeallocated: Bool, detail: String) {
        if !isDeallocated {
            self.retainedCount += 1
        }
        logger.info("Lifecycle(\(platform)): 해제 확인 \(isDeallocated ? "메모리에서 사라짐" : "남아 있음") \(detail) retained=\(self.retainedCount)")
    }
}
