import Foundation
import SwiftUI

/// D4 측정 한 단계의 결과.
struct DatabasePerfResult: Identifiable {
    let id: Int
    let title: String
    let elapsedMs: Int
    let isPassed: Bool
    let detail: String
}

/// D4 컬렉션 함정 측정용(M12): 클래스 프로퍼티에 직접 append하는 경우.
final class DatabasePerfBox {
    var items: [Int] = []
}

/// D4 데모: 장소 1만 개 규모의 SkipSQL 성능·동시성을 재고 `DBPerf:` 로그와 표로 남긴다.
///
/// - 앱 데이터(`places.sqlite`)와 섞이지 않게 측정 전용 저장소(`perf.sqlite`)를 쓴다. 시작할 때 전부 지운다.
/// - 측정은 D2·D3와 같은 경로(`PlaceRepository` actor 메서드, `PlaceListState`, D3 마커 변환)를 그대로 부른다.
/// - iOS 실행 인자 `-tab lab -labRoute dbPerf -dbPerfAutorun YES`.
struct DatabasePerfView: View {
    // MARK: - Properties
    /// 같은 파일을 여는 actor는 하나여야 한다(직렬화) → 화면이 다시 만들어져도 같은 인스턴스를 쓴다.
    static let repository = PlaceRepository(fileName: "perf.sqlite")
    static let placeCount = 10_000
    @State private var results: [DatabasePerfResult] = []
    @State private var summary = "아직 실행하지 않음"
    @State private var isRunning = false
    @State private var runTask: Task<Void, Never>?
    @State private var hasAutorun = false
    @AppStorage("dbPerfAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        List {
            Section {
                Text(self.summary)
                    .font(.caption)
                Button(self.isRunning ? "측정 중…" : "D4 측정 실행") {
                    // Skip(Android)의 `Task {}`는 메인 스레드가 아니다(D4 관찰) → 양 플랫폼 조건을 같게 메인에서 돌린다.
                    self.runTask = Task { @MainActor in
                        await self.runScenario()
                    }
                }
                .disabled(self.isRunning)
            }
            Section("결과") {
                ForEach(self.results) { result in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((result.isPassed ? "✅ " : "❌ ") + result.title + " — \(result.elapsedMs)ms")
                        Text(result.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("DB 성능 (D4)")
        .task {
            if self.autorunOnAppear && !self.hasAutorun {
                self.hasAutorun = true
                await self.runScenario()
            }
        }
        .onDisappear {
            // pop 뒤에도 같은 DB에 쓰기가 남아 다음 측정과 겹치지 않게 한다.
            self.runTask?.cancel()
            self.runTask = nil
        }
    }
}

// MARK: - Method
/// `@MainActor`를 명시한다: Skip은 SwiftUI View를 MainActor로 보지 않아, 격리 없는 `async` 메서드를 `Async.run`
/// (`withContext(Dispatchers.Default)`)으로 감싼다 → 표시가 없으면 Android에서만 백그라운드 스레드에서 돈다(D4, skip-lib `Concurrency.kt`).
@MainActor
private extension DatabasePerfView {
    func runScenario() async {
        guard !self.isRunning else {
            return
        }
        self.isRunning = true
        self.results = []
        self.summary = "측정 중…"
        let start = Date()
        logger.info("DBPerf: 시나리오 시작 (메인 스레드=\(Thread.isMainThread))")
        do {
            try await self.measureBulk()
            try await self.measureSingleInsert()
            self.measureCollectionTrap()
            await self.measureConcurrency()
            try await self.measureNotifications()
        } catch {
            self.record("시나리오 중단", 0, false, "\(error)")
        }
        let failed = self.results.filter { !$0.isPassed }.count
        self.summary = "통과 \(self.results.count - failed) / 실패 \(failed) · 전체 \(Self.elapsedMs(since: start))ms"
        logger.info("DBPerf: 시나리오 끝 — \(self.summary)")
        self.isRunning = false
    }

    /// 1만 개 한 트랜잭션 insert → 전체 조회 → 단건 조회 1천 회 → LIKE 검색 → 마커 변환.
    func measureBulk() async throws {
        let repository = Self.repository
        try await repository.deleteAll(source: "D4 초기화")
        var names: [String] = []
        for index in 0..<Self.placeCount {
            names.append("장소 \(index)")
        }
        var start = Date()
        try await repository.addBatch(names: names, source: "D4 일괄")
        let count = try await repository.count()
        self.record("1만 개 insert(트랜잭션 1회)", Self.elapsedMs(since: start), count == Int64(Self.placeCount), "개수 \(count)")

        start = Date()
        let snapshot = try await repository.fetchAll()
        let places = snapshot.places
        self.record("fetchAll 전체 조회", Self.elapsedMs(since: start), places.count == Self.placeCount, "\(places.count)개(이름순)")

        var ids: [Int64] = []
        for place in places {
            if let id = place.id {
                ids.append(id)
            }
        }
        guard !ids.isEmpty else {
            self.record("단건 조회 1,000회", 0, false, "id 없음")
            return
        }
        start = Date()
        var found = 0
        for index in 0..<1000 {
            let id = ids[(index * 7) % ids.count]
            if try await repository.fetch(id: id) != nil {
                found += 1
            }
        }
        self.record("단건 조회 1,000회(actor 호출 1,000회)", Self.elapsedMs(since: start), found == 1000, "찾음 \(found)")

        start = Date()
        let matches = try await repository.search(keyword: "77")
        // "장소 0"~"장소 9999" 중 "77"을 포함하는 수: 직접 센다.
        var expected = 0
        for name in names {
            if name.contains("77") {
                expected += 1
            }
        }
        self.record("LIKE '%77%' 검색", Self.elapsedMs(since: start), matches.count == expected, "\(matches.count)개(기대 \(expected))")

        start = Date()
        let markers = PlaceMapDemoView.markers(from: places)
        self.record("1만 개 → [MapMarker] 변환(D3 코드)", Self.elapsedMs(since: start), markers.count == Self.placeCount, "\(markers.count)개")
    }

    /// 트랜잭션 없이 1천 개(행마다 커밋 + actor 호출 + 쓰기마다 훅 개수 확인·알림 시도, 구독자 없음).
    func measureSingleInsert() async throws {
        let repository = Self.repository
        let before = try await repository.count()
        let start = Date()
        for index in 0..<1000 {
            _ = try await repository.add(name: "단건 \(index)", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), source: "D4 단건")
        }
        let elapsed = Self.elapsedMs(since: start)
        let after = try await repository.count()
        self.record("insert 1,000회(행마다 커밋)", elapsed, after - before == Int64(1000), "증가 \(after - before) · 행당 약 \(elapsed)µs")
    }

    /// M12 함정 재확인: 클래스 프로퍼티에 1만 번 append vs 지역 배열 후 1회 대입.
    func measureCollectionTrap() {
        let box = DatabasePerfBox()
        var start = Date()
        for index in 0..<Self.placeCount {
            box.items.append(index)
        }
        self.record("클래스 프로퍼티 append 1만 회", Self.elapsedMs(since: start), box.items.count == Self.placeCount, "\(box.items.count)개")

        let other = DatabasePerfBox()
        start = Date()
        var local: [Int] = []
        for index in 0..<Self.placeCount {
            local.append(index)
        }
        other.items = local
        self.record("지역 배열 append 후 1회 대입", Self.elapsedMs(since: start), other.items.count == Self.placeCount, "\(other.items.count)개")
    }

    /// 10개 Task가 100개씩 쓰고, 동시에 10개 Task가 전체를 읽는다.
    func measureConcurrency() async {
        let repository = Self.repository
        do {
            try await repository.deleteAll(source: "D4 동시성 초기화")
        } catch {
            self.record("동시성 초기화", 0, false, "\(error)")
            return
        }
        let start = Date()
        var writers: [Task<Int, Never>] = []
        for writer in 0..<10 {
            writers.append(Task {
                var errors = 0
                for index in 0..<100 {
                    do {
                        _ = try await repository.add(name: "W\(writer)-\(index)", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), source: "D4 동시 쓰기")
                    } catch {
                        logger.error("DBPerf: 동시 쓰기 실패 W\(writer)-\(index) \(error)")
                        errors += 1
                    }
                }
                return errors
            })
        }
        var readers: [Task<Int, Never>] = []
        for reader in 0..<10 {
            readers.append(Task {
                var errors = 0
                for _ in 0..<5 {
                    do {
                        _ = try await repository.fetchAll()
                    } catch {
                        logger.error("DBPerf: 동시 읽기 실패 R\(reader) \(error)")
                        errors += 1
                    }
                }
                return errors
            })
        }
        var errors = 0
        for task in writers {
            errors += await task.value
        }
        for task in readers {
            errors += await task.value
        }
        let elapsed = Self.elapsedMs(since: start)
        do {
            let count = try await repository.count()
            self.record("동시 쓰기 10×100 + 읽기 10×5", elapsed, errors == 0 && count == Int64(1000), "오류 \(errors) · 최종 \(count)개(기대 1000)")
        } catch {
            self.record("동시 쓰기 10×100 + 읽기 10×5", elapsed, false, "count 실패 \(error)")
        }
    }

    /// 단건 쓰기 100회 연속(알림 100회) → `PlaceListState`가 마지막 데이터로 수렴하는지, 재조회는 몇 번인지.
    func measureNotifications() async throws {
        let repository = Self.repository
        let state = PlaceListState(repository: repository)
        await state.start()
        let session = state.session
        let base = state.places.count
        let reloadsBefore = state.reloadCount
        let start = Date()
        let expected = base + 100
        var writeMs = 0
        var elapsed = 0
        // 실패·취소에도 구독을 해제한다. `defer`는 쓰지 않는다(Skip: defer 안 async 호출 불가, D2).
        do {
            for index in 0..<100 {
                _ = try await repository.add(name: "알림 \(index)", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), source: "D4 알림")
            }
            writeMs = Self.elapsedMs(since: start)
            // 50ms 간격 폴링이라 수렴 시간은 최대 +50ms 오차가 있다.
            var waited = 0
            while state.places.count != expected && waited < 300 {
                try await Task.sleep(nanoseconds: 50_000_000)
                waited += 1
            }
            elapsed = Self.elapsedMs(since: start)
            // 마지막 재조회가 더 올 수 있어 잠깐 더 기다린 뒤 센다.
            try await Task.sleep(nanoseconds: 1_000_000_000)
        } catch {
            await state.stop(session: session)
            throw error
        }
        let reloads = state.reloadCount - reloadsBefore
        await state.stop(session: session)
        let isConverged = state.places.count == expected && state.places.contains { $0.name == "알림 99" }
        self.record("단건 쓰기 100회 → 상태 수렴", elapsed, isConverged, "쓰기 \(writeMs)ms · 상태 \(state.places.count)개(기대 \(expected)) · 반영된 재조회 \(reloads)회")
    }

    func record(_ title: String, _ elapsedMs: Int, _ isPassed: Bool, _ detail: String) {
        self.results.append(DatabasePerfResult(id: self.results.count, title: title, elapsedMs: elapsedMs, isPassed: isPassed, detail: detail))
        logger.info("DBPerf: \(isPassed ? "✅" : "❌") \(title) \(elapsedMs)ms — \(detail)")
    }

    static func elapsedMs(since start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000.0).rounded())
    }
}
