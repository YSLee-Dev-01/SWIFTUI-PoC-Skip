import Foundation
import SwiftUI

/// sheet로 편집할 장소(`.sheet(item:)`은 `Identifiable`이 필요하다).
struct PlaceSelection: Identifiable {
    let id: Int64
    let place: Place
}

/// D3 데모: DB 장소를 지도 마커로 보여 주고, 마커 탭 → 수정·이동·삭제 / 지도 탭 → 추가를 DB에 저장해 지도에 반영한다.
///
/// - 쓰기는 모두 `PlaceListState` → `PlaceRepository`를 거치고, 지도는 변경 훅 → 재조회 → `markers`로만 바뀐다(D2 경로).
/// - 하단 목록 패널은 별도 `PlaceListState`(두 번째 구독자)다. 같은 쓰기가 두 상태에 모두 반영되는지 본다.
/// - 자동 시나리오는 사용자 동작과 같은 핸들러(`handleMarkerTap`, `save`, `deletePlace`, `handleMapTap`)를 직접 부른다.
///   실제 탭은 검증 스크립트가 시나리오 뒤에 따로 한다(시나리오 끝에서 첫 장소를 지도 가운데로 옮긴다).
/// - iOS 실행 인자 `-tab lab -labRoute placeMap -placeMapAutorun YES`.
struct PlaceMapDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState(initialCamera: MapCamera(target: PlaceMapDemoView.cityHall, zoom: 15.0))
    @State private var places = PlaceListState(repository: PlaceRepository.shared)
    @State private var listPanel = PlaceListState(repository: PlaceRepository.shared)
    @State private var selection: PlaceSelection?
    @State private var isAddMode = false
    @State private var lastEvent = "-"
    @State private var isRunning = false
    @State private var hasAutorun = false
    @AppStorage("placeMapAutorun") private var autorunOnAppear = false
    private static let cityHall = MapCoordinate(latitude: 37.5666, longitude: 126.9784)

    /// DB 장소 → 지도 마커. 메모가 있으면 빨간색, 없으면 파란색.
    private var markers: [MapMarker] {
        Self.markers(from: self.places.places)
    }

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(
                state: self.mapState,
                markers: self.markers,
                // 아래에 목록 패널이 있어 가장자리에 닿지 않는다 → Skip(Android)이 패널·탭바까지 덮지 않게 끈다(CLAUDE.md [M2]).
                ignoresSafeArea: false,
                onMarkerTap: { id in
                    self.handleMarkerTap(id)
                },
                onMapTap: { coordinate in
                    self.handleMapTap(coordinate)
                }
            )
            PlaceListPanelView(state: self.listPanel)
        }
        .navigationTitle("DB ↔ 지도 (D3)")
        .sheet(item: self.$selection) { selection in
            self.editSheet(for: selection)
        }
        .task {
            await self.places.start()
            await self.listPanel.start()
            guard !self.hasAutorun else {
                return
            }
            self.hasAutorun = true
            if self.autorunOnAppear {
                await self.runScenario()
            }
        }
        .onDisappear {
            let places = self.places
            let listPanel = self.listPanel
            let placesSession = places.session
            let listPanelSession = listPanel.session
            Task { @MainActor in
                await places.stop(session: placesSession)
                await listPanel.stop(session: listPanelSession)
            }
        }
    }
}

// MARK: - View
private extension PlaceMapDemoView {
    func editSheet(for selection: PlaceSelection) -> some View {
        PlaceEditSheetView(
            place: selection.place,
            onSave: { updated in
                Task { @MainActor in
                    await self.save(updated)
                }
            },
            onDelete: {
                Task { @MainActor in
                    await self.deletePlace(id: selection.id)
                }
            }
        )
    }

    var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("마커 \(self.places.places.count)개 · \(self.isAddMode ? "추가 모드: 지도를 탭하세요" : "마커를 탭해 편집") · \(self.lastEvent)")
                .font(.caption)
            HStack(spacing: 6) {
                Button(self.isAddMode ? "추가 취소" : "추가 모드") {
                    self.isAddMode.toggle()
                }
                Button(self.isRunning ? "실행 중…" : "D3 시나리오") {
                    Task { @MainActor in
                        await self.runScenario()
                    }
                }
                .disabled(self.isRunning)
            }
            .buttonStyle(.bordered)
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Method
/// D4 측정(`DatabasePerfView`)이 같은 변환을 재므로 internal로 둔다.
extension PlaceMapDemoView {
    static func markerId(_ id: Int64) -> String {
        "place-\(id)"
    }

    static func markers(from places: [Place]) -> [MapMarker] {
        var markers: [MapMarker] = []
        for place in places {
            guard let id = place.id else {
                continue
            }
            markers.append(MapMarker(id: Self.markerId(id), coordinate: place.coordinate, caption: place.name, tint: place.memo == nil ? MarkerSeed.blue : MarkerSeed.red, infoText: place.memo))
        }
        return markers
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension PlaceMapDemoView {
    func handleMarkerTap(_ markerId: String) {
        guard let place = self.places.places.first(where: { $0.id.map { Self.markerId($0) } == markerId }), let id = place.id else {
            logger.error("D3: 탭한 마커의 장소 없음 \(markerId)")
            return
        }
        self.lastEvent = "탭 \(place.name)"
        logger.info("D3: 마커 탭 \(markerId) → 편집 sheet (\(place.name))")
        self.selection = PlaceSelection(id: id, place: place)
    }

    func handleMapTap(_ coordinate: MapCoordinate) {
        guard self.isAddMode else {
            self.selection = nil
            return
        }
        self.isAddMode = false
        let name = "새 장소 \(self.places.places.count + 1)"
        self.lastEvent = "추가 \(name)"
        logger.info("D3: 지도 탭 → 추가 \(name) (\(coordinate.latitude), \(coordinate.longitude))")
        Task { @MainActor in
            await self.places.add(name: name, coordinate: coordinate)
        }
    }

    func save(_ place: Place) async {
        self.lastEvent = "저장 \(place.name)"
        logger.info("D3: 저장 \(place.name) memo=\(place.memo ?? "nil") (\(place.coordinate.latitude), \(place.coordinate.longitude))")
        await self.places.update(place)
    }

    func deletePlace(id: Int64) async {
        self.lastEvent = "삭제 id \(id)"
        logger.info("D3: 삭제 id=\(id)")
        await self.places.delete(id: id)
    }

    /// 사용자 동작과 같은 핸들러로 추가 → 탭·편집 → 이동 → 삭제 → 지도 탭 추가를 돌리고, 지도 마커와 목록 패널 반영을 확인한다.
    func runScenario() async {
        guard !self.isRunning else {
            return
        }
        self.isRunning = true
        defer {
            self.isRunning = false
        }
        logger.info("D3: 시나리오 시작")
        var failed = 0

        await self.places.deleteAll()
        failed += await self.expect("전체 삭제 → 마커 0 / 목록 0") { self.markers.isEmpty && self.listPanel.places.isEmpty } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        let seeds = [("시청", Self.cityHall), ("광화문", MapCoordinate(latitude: 37.5716, longitude: 126.9768)), ("을지로", MapCoordinate(latitude: 37.5640, longitude: 126.9850))]
        for (name, coordinate) in seeds {
            await self.places.add(name: name, coordinate: coordinate)
        }
        failed += await self.expect("DB 3개 → 마커 3 / 목록 3") { self.markers.count == 3 && self.listPanel.places.count == 3 } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        guard let target = self.places.places.first(where: { $0.name == "시청" }), let targetId = target.id else {
            logger.error("D3: ❌ 시청 장소 없음")
            return
        }
        self.handleMarkerTap(Self.markerId(targetId))
        failed += await self.expect("마커 탭 → sheet 선택") { self.selection?.id == targetId } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }
        guard await Self.pause(seconds: 1.0) else {
            return
        }

        var edited = target
        edited.name = "시청 (수정)"
        edited.memo = "D3 메모"
        await self.save(edited)
        self.selection = nil
        failed += await self.expect("이름·메모 저장 → 마커 캡션·색 갱신 / 목록") {
            self.markers.contains { $0.caption == "시청 (수정)" && $0.tint == MarkerSeed.red } && self.listPanel.places.contains { $0.name == "시청 (수정)" }
        } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        var moved = edited
        moved.coordinate = MapCoordinate(latitude: edited.coordinate.latitude + 0.002, longitude: edited.coordinate.longitude)
        await self.save(moved)
        failed += await self.expect("위치 이동 → 마커 좌표 갱신") {
            self.markers.contains { $0.id == Self.markerId(targetId) && abs($0.coordinate.latitude - moved.coordinate.latitude) < 0.000001 }
        } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        if let second = self.places.places.first(where: { $0.name == "을지로" }), let secondId = second.id {
            await self.deletePlace(id: secondId)
        }
        failed += await self.expect("삭제 → 마커 2 / 목록 2") { self.markers.count == 2 && self.listPanel.places.count == 2 } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        self.isAddMode = true
        self.handleMapTap(MapCoordinate(latitude: 37.5650, longitude: 126.9720))
        failed += await self.expect("추가 모드 지도 탭 → 마커 3 / 목록 3") { self.markers.count == 3 && self.listPanel.places.count == 3 } ? 0 : 1
        guard !Self.isScenarioCancelled() else {
            return
        }

        // 실제 탭 확인용: 수정한 장소를 지도 가운데로 옮긴다.
        self.mapState.move(to: MapCamera(target: moved.coordinate, zoom: 16.0), animation: .none)
        self.lastEvent = "시나리오 실패 \(failed)"
        logger.info("D3: 시나리오 끝 — 실패 \(failed), 마커 \(self.markers.map { $0.caption }.joined(separator: ","))")
    }

    /// 조건이 참이 될 때까지(최대 3초) 기다린다. 취소되면 바로 false.
    func expect(_ title: String, _ condition: () -> Bool) async -> Bool {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > 3.0 {
                logger.error("D3: ❌ \(title) — 3초 안에 반영 안 됨 (마커 \(self.markers.count), 목록 \(self.listPanel.places.count))")
                return false
            }
            guard await Self.pause(seconds: 0.02) else {
                return false
            }
        }
        let elapsed = Int(Date().timeIntervalSince(start) * 1000.0)
        logger.info("D3: ✅ \(title) — \(elapsed)ms")
        return true
    }

    /// 취소되면 false.
    static func pause(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("D3: 대기 취소 \(error)")
            return false
        }
    }

    /// 화면을 떠나 시나리오 Task가 취소됐으면 남은 쓰기를 하지 않는다.
    static func isScenarioCancelled() -> Bool {
        if Task.isCancelled {
            logger.info("D3: 시나리오 취소 — 남은 단계 건너뜀")
            return true
        }
        return false
    }
}

/// 지도 아래 목록 패널. 지도와 별개의 `PlaceListState`를 쓴다(두 번째 구독자).
struct PlaceListPanelView: View {
    // MARK: - Properties
    let state: PlaceListState

    // MARK: - View
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("목록 패널 \(self.state.places.count)개 · 갱신 \(self.state.reloadCount)회")
                .font(.caption)
            Text(self.state.places.map { $0.name }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

/// 마커 탭으로 여는 편집 sheet. 저장·이동·삭제 후 닫힌다.
struct PlaceEditSheetView: View {
    // MARK: - Properties
    let place: Place
    let onSave: (Place) -> Void
    let onDelete: () -> Void
    @State private var name: String
    @State private var memo: String
    @Environment(\.dismiss) private var dismiss

    // MARK: - Init
    init(place: Place, onSave: @escaping (Place) -> Void, onDelete: @escaping () -> Void) {
        self.place = place
        self.onSave = onSave
        self.onDelete = onDelete
        self._name = State(initialValue: place.name)
        self._memo = State(initialValue: place.memo ?? "")
    }

    // MARK: - View
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("장소 편집")
                .font(.title2)
            Text("id \(self.place.id.map { String($0) } ?? "-") · \(self.place.coordinate.latitude), \(self.place.coordinate.longitude)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("이름", text: self.$name)
                .textFieldStyle(.roundedBorder)
            TextField("메모", text: self.$memo)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                Button("저장") {
                    self.onSave(self.edited(latitudeOffset: 0.0))
                    self.dismiss()
                }
                Button("북쪽으로 이동") {
                    self.onSave(self.edited(latitudeOffset: 0.002))
                    self.dismiss()
                }
                Button("삭제", role: .destructive) {
                    self.onDelete()
                    self.dismiss()
                }
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .padding()
        .presentationDetents([.medium])
    }
}

// MARK: - Method
private extension PlaceEditSheetView {
    func edited(latitudeOffset: Double) -> Place {
        var updated = self.place
        updated.name = self.name
        updated.memo = self.memo.isEmpty ? nil : self.memo
        updated.coordinate = MapCoordinate(latitude: self.place.coordinate.latitude + latitudeOffset, longitude: self.place.coordinate.longitude)
        return updated
    }
}
