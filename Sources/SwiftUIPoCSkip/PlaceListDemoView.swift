import Foundation
import SwiftUI

/// D2 데모: actor 저장소 + `@Observable` 상태로 DB 목록을 보여 주고, 쓰기 후 화면 갱신과 재시작 후 유지를 확인한다.
///
/// - 자동 시나리오는 단계마다 쓰기 → 상태 반영까지 걸린 시간을 `Store: ✅/❌` 로그로 남긴다.
/// - 시나리오 끝의 개수를 `@AppStorage("placesExpectedCount")`에 저장하고, 다음 실행의 첫 로드에서 비교한다(재시작 후 유지).
/// - iOS 실행 인자 `-tab lab -labRoute places -placesAutorun YES`.
struct PlaceListDemoView: View {
    // MARK: - Properties
    @State private var state = PlaceListState(repository: PlaceRepository.shared)
    @State private var isRunning = false
    @State private var summary = "-"
    @State private var hasAutorun = false
    @AppStorage("placesAutorun") private var autorunOnAppear = false
    @AppStorage("placesExpectedCount") private var expectedCount = -1

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            List {
                ForEach(self.state.places, id: \.id) { place in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                        Text("id \(place.id.map { String($0) } ?? "-") · \(place.coordinate.latitude), \(place.coordinate.longitude)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("DB → 화면 (D2)")
        .task {
            await self.state.start()
            guard !self.hasAutorun else {
                return
            }
            self.hasAutorun = true
            self.checkPersistence()
            if self.autorunOnAppear {
                await self.runScenario()
            }
        }
        .onDisappear {
            let state = self.state
            let session = state.session
            Task { @MainActor in
                await state.stop(session: session)
            }
        }
    }
}

// MARK: - View
private extension PlaceListDemoView {
    var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(self.state.places.count)개 · 갱신 \(self.state.reloadCount)회 · \(self.state.lastReason)")
                .font(.caption)
            if let errorMessage = self.state.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack(spacing: 6) {
                Button("추가") {
                    Task { @MainActor in
                        await self.state.add(name: "장소 \(self.state.places.count + 1)", coordinate: MapCoordinate(latitude: 37.5666, longitude: 126.9784))
                    }
                }
                Button("이름 변경") {
                    guard let first = self.state.places.first, let id = first.id else {
                        return
                    }
                    Task { @MainActor in
                        await self.state.rename(id: id, to: first.name + "*")
                    }
                }
                Button("삭제") {
                    guard let id = self.state.places.last?.id else {
                        return
                    }
                    Task { @MainActor in
                        await self.state.delete(id: id)
                    }
                }
                Button("외부 쓰기") {
                    Task { @MainActor in
                        await Self.writeExternally()
                    }
                }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            HStack(spacing: 6) {
                Button("전체 삭제") {
                    Task { @MainActor in
                        await self.state.deleteAll()
                    }
                }
                Button(self.isRunning ? "실행 중…" : "D2 시나리오") {
                    Task { @MainActor in
                        await self.runScenario()
                    }
                }
                .disabled(self.isRunning)
            }
            .buttonStyle(.bordered)
            .font(.caption)
            Text(self.summary)
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension PlaceListDemoView {
    /// 이전 실행이 남긴 개수와 첫 로드 개수를 비교한다.
    func checkPersistence() {
        let loaded = self.state.places.count
        if self.expectedCount < 0 {
            logger.info("Store: ℹ️ 재시작 후 유지 — 이전 기록 없음(첫 실행), 현재 \(loaded)개")
        } else if loaded == self.expectedCount {
            logger.info("Store: ✅ 재시작 후 유지 — 기대 \(self.expectedCount)개 = 로드 \(loaded)개 (\(self.state.places.map { $0.name }.joined(separator: ",")))")
        } else {
            logger.error("Store: ❌ 재시작 후 유지 — 기대 \(self.expectedCount)개, 로드 \(loaded)개")
        }
    }

    func runScenario() async {
        guard !self.isRunning else {
            return
        }
        self.isRunning = true
        defer {
            self.isRunning = false
        }
        logger.info("Store: D2 시나리오 시작")
        var failed = 0

        await self.state.deleteAll()
        failed += await self.expect("전체 삭제 → 0개") { self.state.places.isEmpty } ? 0 : 1

        for index in 1...3 {
            await self.state.add(name: "장소 \(index)", coordinate: MapCoordinate(latitude: 37.56 + Double(index) * 0.01, longitude: 126.97))
        }
        failed += await self.expect("추가 3회 → 3개") { self.state.places.count == 3 } ? 0 : 1

        if let first = self.state.places.first, let id = first.id {
            await self.state.rename(id: id, to: "장소 1 (수정)")
        }
        failed += await self.expect("이름 변경 반영") { self.state.places.contains { $0.name == "장소 1 (수정)" } } ? 0 : 1

        if let id = self.state.places.last?.id {
            await self.state.delete(id: id)
        }
        failed += await self.expect("삭제 → 2개") { self.state.places.count == 2 } ? 0 : 1

        await Self.writeExternally()
        failed += await self.expect("외부 쓰기(상태 미경유, 훅 경로) → 4개") { self.state.places.count == 4 } ? 0 : 1

        // Skip(Android)은 `@AppStorage`에 쓴 직후 같은 흐름에서 다시 읽으면 이전 값이 나온다(저장은 됨) → 지역 값을 쓴다.
        let finalCount = self.state.places.count
        self.expectedCount = finalCount
        self.summary = "시나리오: 실패 \(failed) · 다음 실행 기대 \(finalCount)개"
        logger.info("Store: D2 시나리오 끝 — 실패 \(failed), 저장한 기대 개수 \(finalCount)")
    }

    /// 조건이 참이 될 때까지(최대 3초) 기다리고, 걸린 시간과 함께 결과를 남긴다.
    func expect(_ title: String, _ condition: () -> Bool) async -> Bool {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > 3.0 {
                logger.error("Store: ❌ \(title) — 3초 안에 반영 안 됨 (현재 \(self.state.places.count)개)")
                return false
            }
            do {
                try await Task.sleep(nanoseconds: 20_000_000)
            } catch {
                logger.info("Store: 대기 취소 \(error)")
                return false
            }
        }
        let elapsed = Int(Date().timeIntervalSince(start) * 1000.0)
        logger.info("Store: ✅ \(title) — 쓰기 후 상태 반영 대기 \(elapsed)ms")
        return true
    }

    /// 상태 객체를 거치지 않고 저장소에 직접 쓴다(동기화·다른 화면의 쓰기를 흉내).
    static func writeExternally() async {
        do {
            try await PlaceRepository.shared.addBatch(names: ["외부 A", "외부 B"], source: "외부")
        } catch {
            logger.error("Store: 외부 쓰기 실패 — \(error)")
        }
    }
}
