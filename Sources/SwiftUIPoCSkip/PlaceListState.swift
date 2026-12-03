import Foundation
import Observation

/// D2: 장소 목록 화면 상태. DB 쓰기 결과를 직접 꽂지 않고, 저장소의 `onChange` → `reload()` 한 경로로만 갱신한다.
///
/// - 상태가 일으킨 쓰기와 다른 경로의 쓰기(동기화 등)가 같은 방식으로 화면에 반영된다.
/// - 재조회가 겹치면 저장소가 매긴 데이터 버전이 더 큰 스냅샷만 반영한다(늦게 끝난 옛 결과가 새 결과를 덮지 않게).
/// - 구독은 `start()`/`stop(session:)`으로 명시적으로 관리한다. Skip(Android)은 `[weak self]`를 강한 참조로 바꾸므로 weak로 해제를 기대할 수 없다.
/// - `onDisappear`에서 예약한 `stop`이 곧바로 다시 나타난 화면의 `start` 뒤에 도착할 수 있다 → 세션 번호가 같을 때만 해제한다(D3 리뷰).
@MainActor
@Observable
final class PlaceListState {
    // MARK: - Properties
    private(set) var places: [Place] = []
    private(set) var isLoaded = false
    private(set) var reloadCount = 0
    private(set) var lastReason = "-"
    private(set) var errorMessage: String?
    @ObservationIgnored let repository: PlaceRepository
    @ObservationIgnored private var appliedVersion = -1
    @ObservationIgnored private var observerId: Int?
    /// `start()`마다 1씩 오른다. `stop(session:)`은 이 값이 같을 때만 해제한다.
    @ObservationIgnored private(set) var session = 0

    // MARK: - Init
    init(repository: PlaceRepository) {
        self.repository = repository
    }

    // MARK: - Method
    /// 변경 알림을 연결하고 첫 로드를 한다. 화면이 나타날 때 부른다.
    func start() async {
        // 이미 구독 중이어도 세션은 올린다 → 직전 화면 이탈에서 예약된 stop을 무효로 만든다.
        self.session += 1
        guard self.observerId == nil else {
            return
        }
        // 강한 캡처: 해제는 `stop()`이 맡는다(양 플랫폼 동작을 같게 한다).
        self.observerId = await self.repository.addObserver { change in
            Task { @MainActor in
                await self.reload(reason: "\(change.source) 쓰기 \(change.rowCount)행")
            }
        }
        await self.reload(reason: "첫 로드")
        self.isLoaded = true
    }

    /// 변경 구독을 해제한다. 화면이 사라질 때 그 시점의 `session`을 넘긴다.
    func stop(session: Int) async {
        guard session == self.session else {
            logger.info("Store: 해제 건너뜀 — 세션 \(session) ≠ 현재 \(self.session)(다시 시작됨)")
            return
        }
        guard let id = self.observerId else {
            return
        }
        self.observerId = nil
        await self.repository.removeObserver(id: id)
    }

    func reload(reason: String) async {
        do {
            let snapshot = try await self.repository.fetchAll()
            guard snapshot.version > self.appliedVersion else {
                logger.info("Store: 옛 스냅샷 v\(snapshot.version) 버림(반영된 v\(self.appliedVersion)) — \(reason)")
                return
            }
            self.appliedVersion = snapshot.version
            let loaded = snapshot.places
            self.places = loaded
            self.reloadCount += 1
            self.lastReason = reason
            self.errorMessage = nil
            logger.info("Store: 상태 갱신 \(loaded.count)개 — \(reason) (메인 스레드=\(Thread.isMainThread))")
        } catch {
            self.errorMessage = "\(error)"
            logger.error("Store: 재조회 실패 — \(error)")
        }
    }

    func add(name: String, coordinate: MapCoordinate) async {
        await self.perform("추가") {
            _ = try await self.repository.add(name: name, coordinate: coordinate, source: "상태")
        }
    }

    func rename(id: Int64, to name: String) async {
        await self.perform("이름 변경") {
            try await self.repository.rename(id: id, to: name, source: "상태")
        }
    }

    func update(_ place: Place) async {
        await self.perform("수정") {
            try await self.repository.update(place, source: "상태")
        }
    }

    func delete(id: Int64) async {
        await self.perform("삭제") {
            try await self.repository.delete(id: id, source: "상태")
        }
    }

    func deleteAll() async {
        await self.perform("전체 삭제") {
            try await self.repository.deleteAll(source: "상태")
        }
    }
}

// MARK: - Method
private extension PlaceListState {
    func perform(_ title: String, _ operation: () async throws -> Void) async {
        do {
            try await operation()
        } catch {
            self.errorMessage = "\(title) 실패: \(error)"
            logger.error("Store: \(title) 실패 — \(error)")
        }
    }
}
