import SwiftUI

/// M5·M6 데모용 마커 프리셋 (서울시청 z14 화면 안).
enum MarkerSeed {
    static let red = 0xE53935
    static let blue = 0x1E88E5
    static let green = 0x43A047
    static let tints: [Int] = [MarkerSeed.red, MarkerSeed.blue, MarkerSeed.green]
    /// 공통 `Resources/Module.xcassets`의 깃발 이미지(M6).
    /// `initial`보다 먼저 선언해야 한다: Kotlin companion object는 선언 순서대로 초기화되어, 뒤에 선언된 값을 참조하면 null이 된다(M6).
    static let flagAsset = "marker_flag"

    static let initial: [MapMarker] = [
        MapMarker(id: "A", coordinate: MapCoordinate(latitude: 37.5666, longitude: 126.9784), caption: "A 시청", tint: MarkerSeed.red),
        MapMarker(id: "B", coordinate: MapCoordinate(latitude: 37.5716, longitude: 126.9768), caption: "B 광화문", tint: MarkerSeed.blue),
        MapMarker(id: "C", coordinate: MapCoordinate(latitude: 37.5640, longitude: 126.9850), caption: "C 을지로", tint: MarkerSeed.green, icon: .asset(MarkerSeed.flagAsset), infoText: "C 공통 에셋 마커")
    ]
}

/// M5·M6 데모: SwiftUI 상태(`[MapMarker]`)로 마커를 추가·삭제·갱신하고(M5),
/// 마커 탭 → 선택(정보창) → 정보창 탭 → sheet → 수정이 지도에 반영되는지 본다(M6). 지도 탭은 선택을 해제한다.
///
/// 시뮬레이터 자동 검증용으로 "자동 실행" 시나리오가 있다. iOS는 실행 인자 `-markerDemoAutorun YES`로도 시작한다.
struct MarkerDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()
    @State private var markers = MarkerSeed.initial
    /// 정보창을 열 마커 id(M6).
    @State private var selectedMarkerId: String?
    /// sheet로 보여 줄 마커(정보창 탭 시).
    @State private var detailMarker: MapMarker?
    @State private var markerTapCount = 0
    @State private var mapTapCount = 0
    @State private var lastEvent = "이벤트 없음"
    @State private var addedCount = 0
    @State private var isAutorunning = false
    /// 버튼으로 시작한 시나리오. 화면을 떠나면 취소한다(`.task`와 달리 자동 취소되지 않는다).
    @State private var scenarioTask: Task<Void, Never>?
    @AppStorage("markerDemoAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(
                state: self.mapState,
                markers: self.markers,
                onMarkerTap: { id in
                    self.handleMarkerTap(id)
                },
                onMapTap: { coordinate in
                    self.handleMapTap(coordinate)
                },
                selectedMarkerId: self.selectedMarkerId,
                onInfoWindowTap: { id in
                    self.handleInfoWindowTap(id)
                }
            )
        }
        .sheet(item: self.$detailMarker) { marker in
            MarkerDetailSheet(
                marker: marker,
                onUpdate: { updated in
                    self.replace(updated)
                },
                onDelete: {
                    self.remove(id: marker.id)
                }
            )
        }
        .task {
            if self.autorunOnAppear {
                await self.runScenario()
            }
        }
        .onDisappear {
            self.scenarioTask?.cancel()
            self.scenarioTask = nil
        }
    }
}

// MARK: - View
private extension MarkerDemoView {
    var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("추가") {
                    self.addMarkerAtCenter()
                }
                .buttonStyle(.bordered)
                Button("초기화") {
                    self.markers = MarkerSeed.initial
                    self.selectedMarkerId = nil
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(self.isAutorunning ? "실행 중…" : "자동 실행") {
                    self.scenarioTask = Task {
                        await self.runScenario()
                    }
                }
                .disabled(self.isAutorunning)
            }
            Text("마커 \(self.markers.count)개 · 선택 \(self.selectedMarkerId ?? "-") · 마커 탭 \(self.markerTapCount) · 지도 탭 \(self.mapTapCount)")
                .font(.caption)
            Text(self.lastEvent)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Method
private extension MarkerDemoView {
    func handleMarkerTap(_ id: String) {
        self.markerTapCount += 1
        self.lastEvent = "마커 탭 \(id)"
        logger.info("Marker: 데모 마커 탭 id=\(id) (마커 \(self.markerTapCount) / 지도 \(self.mapTapCount))")
        // 같은 마커를 다시 탭하면 선택 해제(정보창 닫기).
        self.selectedMarkerId = self.selectedMarkerId == id ? nil : id
    }

    func handleInfoWindowTap(_ id: String) {
        self.lastEvent = "정보창 탭 \(id)"
        logger.info("Marker: 데모 정보창 탭 id=\(id) (마커 \(self.markerTapCount) / 지도 \(self.mapTapCount))")
        self.detailMarker = self.markers.first { $0.id == id }
    }

    func handleMapTap(_ coordinate: MapCoordinate) {
        self.mapTapCount += 1
        let lat = (coordinate.latitude * 10000.0).rounded() / 10000.0
        let lng = (coordinate.longitude * 10000.0).rounded() / 10000.0
        self.lastEvent = "지도 탭 \(lat), \(lng)"
        logger.info("Marker: 데모 지도 탭 (마커 \(self.markerTapCount) / 지도 \(self.mapTapCount))")
        self.selectedMarkerId = nil
    }

    func addMarkerAtCenter() {
        self.addedCount += 1
        let center = self.mapState.camera.target
        let marker = MapMarker(id: "N\(self.addedCount)", coordinate: center, caption: "N\(self.addedCount)", tint: MarkerSeed.tints[self.addedCount % 3])
        self.markers.append(marker)
    }

    func replace(_ marker: MapMarker) {
        guard let index = self.markers.firstIndex(where: { $0.id == marker.id }) else {
            return
        }
        self.markers[index] = marker
    }

    func remove(id: String) {
        self.markers.removeAll { $0.id == id }
        if self.selectedMarkerId == id {
            self.selectedMarkerId = nil
        }
    }

    /// 양 플랫폼에서 같은 순서로 마커를 바꿔 diff 로그(생성/삭제/갱신/총)를 비교한다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Marker: 자동 실행 시작")
        guard await self.waitForMapReady() else { return }
        self.markers = MarkerSeed.initial
        self.selectedMarkerId = nil
        guard await Self.step("0 초기 3개") else { return }
        // 1. 추가 (SDK 기본 아이콘 — tinted와 색 비교용)
        self.markers.append(MapMarker(id: "D", coordinate: MapCoordinate(latitude: 37.5690, longitude: 126.9820), caption: "D 기본", tint: MarkerSeed.red, icon: .sdkDefault))
        guard await Self.step("1 D 추가 → 생성1 총4") else { return }
        // 2. 캡션·색 갱신
        self.markers[1].caption = "B 캡션변경"
        self.markers[2].tint = MarkerSeed.red
        guard await Self.step("2 B 캡션 + C 색 → 갱신2") else { return }
        // 3. 위치 갱신
        self.markers[0].coordinate = MapCoordinate(latitude: 37.5676, longitude: 126.9794)
        guard await Self.step("3 A 위치 → 갱신1") else { return }
        // 4. 삭제
        self.remove(id: "D")
        guard await Self.step("4 D 삭제 → 삭제1 총3") else { return }
        // 5. 같은 값 다시 대입 → diff 없음(로그 없음)
        self.markers = self.markers.map { $0 }
        guard await Self.step("5 같은 값 재대입 → 변화 없음") else { return }
        // 6. 일괄 교체
        self.markers = [
            MapMarker(id: "E", coordinate: MapCoordinate(latitude: 37.5650, longitude: 126.9760), caption: "E", tint: MarkerSeed.blue),
            MapMarker(id: "F", coordinate: MapCoordinate(latitude: 37.5680, longitude: 126.9830), caption: "F", tint: MarkerSeed.green)
        ]
        guard await Self.step("6 일괄 교체 → 생성2 삭제3 총2") else { return }
        // 7. 원위치
        self.markers = MarkerSeed.initial
        guard await Self.step("7 초기화 → 생성3 삭제2 총3") else { return }
        // --- M6: 정보창·아이콘 ---
        // 8. A 선택 → 정보창 열림
        self.selectedMarkerId = "A"
        guard await Self.step("8 A 선택 → 정보창 열림 A") else { return }
        // 9. 선택된 마커의 정보창 텍스트 변경 → 갱신1 + 텍스트 갱신
        self.markers[0].infoText = "A 정보 변경"
        guard await Self.step("9 A infoText → 갱신1 + 정보창 텍스트 갱신") else { return }
        // 10. 선택된 마커의 아이콘을 공통 에셋으로 → 갱신1, 정보창 유지
        self.markers[0].icon = .asset(MarkerSeed.flagAsset)
        guard await Self.step("10 A 아이콘 → asset, 갱신1") else { return }
        // 11. C 선택 → 정보창이 C로 이동
        self.selectedMarkerId = "C"
        guard await Self.step("11 C 선택 → 정보창 열림 C") else { return }
        // 12. 선택된 C를 목록에서만 삭제(선택 id는 남김) → 플랫폼이 스스로 정보창을 닫는지 확인
        self.markers.removeAll { $0.id == "C" }
        guard await Self.step("12 선택된 C 삭제 → 삭제1 + 정보창 닫힘") else { return }
        // 12b. 선택 id("C")를 유지한 채 같은 id를 다시 추가 → 새 SDK 마커에 정보창이 다시 열린다(M6 리뷰 #1)
        self.markers.append(MarkerSeed.initial[2])
        guard await Self.step("12b 선택 유지 + C 재추가 → 생성1 + 정보창 열림 C") else { return }
        // 13. 원위치
        self.selectedMarkerId = nil
        self.markers = MarkerSeed.initial
        guard await Self.step("13 선택 해제 + 초기화 → 갱신1 + 정보창 닫힘") else { return }
        logger.info("Marker: 자동 실행 끝")
    }

    func waitForMapReady() async -> Bool {
        var waited = 0
        while !self.mapState.isMapReady {
            guard waited < 50, await Self.wait(seconds: 0.1) else {
                logger.error("Marker: 지도 준비 대기 실패")
                return false
            }
            waited += 1
        }
        return true
    }

    /// 단계 이름을 남기고 1초 기다린다(diff 로그는 다음 렌더링에서 찍힌다).
    static func step(_ name: String) async -> Bool {
        logger.info("Marker: 단계 \(name)")
        return await Self.wait(seconds: 1.0)
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Marker: 자동 실행 취소 \(error)")
            return false
        }
    }
}

/// 마커 탭 시 뜨는 sheet. 캡션·색 변경과 삭제를 호출 측 상태에 돌려준다.
struct MarkerDetailSheet: View {
    // MARK: - Properties
    let marker: MapMarker
    let onUpdate: (MapMarker) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    // MARK: - View
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(self.marker.caption)
                .font(.title2)
            Text("id \(self.marker.id) · \(self.marker.coordinate.latitude), \(self.marker.coordinate.longitude)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("캡션 변경") {
                    var updated = self.marker
                    updated.caption = self.marker.caption + "*"
                    self.onUpdate(updated)
                    self.dismiss()
                }
                .buttonStyle(.bordered)
                Button("색 변경") {
                    var updated = self.marker
                    let index = MarkerSeed.tints.firstIndex(of: self.marker.tint) ?? 0
                    updated.tint = MarkerSeed.tints[(index + 1) % MarkerSeed.tints.count]
                    self.onUpdate(updated)
                    self.dismiss()
                }
                .buttonStyle(.bordered)
                Button("삭제", role: .destructive) {
                    self.onDelete()
                    self.dismiss()
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding()
        .presentationDetents([.medium])
    }
}
