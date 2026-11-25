import SwiftUI

/// M7 데모용 오버레이 프리셋 (서울시청 z14 화면 안).
enum OverlaySeed {
    static let blue = MapColor(rgb: 0x1E88E5)
    static let green = MapColor(rgb: 0x43A047)
    static let red = MapColor(rgb: 0xE53935)
    static let purple = MapColor(rgb: 0x7C3AED)

    static let initial: [MapOverlay] = [
        MapOverlay(
            id: "line",
            kind: .polyline,
            coordinates: [
                MapCoordinate(latitude: 37.5700, longitude: 126.9700),
                MapCoordinate(latitude: 37.5705, longitude: 126.9760),
                MapCoordinate(latitude: 37.5690, longitude: 126.9820)
            ],
            strokeColor: OverlaySeed.blue,
            strokeWidth: 6.0
        ),
        MapOverlay(
            id: "area",
            kind: .polygon,
            coordinates: [
                MapCoordinate(latitude: 37.5640, longitude: 126.9690),
                MapCoordinate(latitude: 37.5640, longitude: 126.9750),
                MapCoordinate(latitude: 37.5595, longitude: 126.9750),
                MapCoordinate(latitude: 37.5595, longitude: 126.9690)
            ],
            strokeColor: OverlaySeed.green,
            strokeWidth: 2.0,
            fillColor: MapColor(rgb: 0x43A047, alpha: 0.3),
            dash: 6.0,
            gap: 4.0
        ),
        MapOverlay(
            id: "circle",
            kind: .circle,
            coordinates: [MapCoordinate(latitude: 37.5615, longitude: 126.9850)],
            radius: 250.0,
            strokeColor: OverlaySeed.red,
            strokeWidth: 2.0,
            fillColor: MapColor(rgb: 0xE53935, alpha: 0.3)
        ),
        MapOverlay(
            id: "route",
            kind: .path,
            coordinates: [
                MapCoordinate(latitude: 37.5735, longitude: 126.9800),
                MapCoordinate(latitude: 37.5685, longitude: 126.9880),
                MapCoordinate(latitude: 37.5650, longitude: 126.9905)
            ],
            strokeColor: OverlaySeed.purple,
            strokeWidth: 8.0,
            progress: 0.5
        )
    ]
}

/// M7 데모: SwiftUI 상태(`[MapOverlay]`)로 폴리라인·폴리곤·원·경로선을 그리고 바꾼다.
///
/// 시뮬레이터 자동 검증용으로 "자동 실행" 시나리오가 있다. iOS는 실행 인자 `-overlayDemoAutorun YES`로도 시작한다.
struct OverlayDemoView: View {
    // MARK: - Properties
    @State private var overlays = OverlaySeed.initial
    @State private var mapState = NaverMapState()
    @State private var isAutorunning = false
    @State private var scenarioTask: Task<Void, Never>?
    @AppStorage("overlayDemoAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(state: self.mapState, overlays: self.overlays)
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
private extension OverlayDemoView {
    var controls: some View {
        HStack(spacing: 8) {
            Text("오버레이 \(self.overlays.count)개")
                .font(.caption)
            Spacer()
            Button("초기화") {
                self.overlays = OverlaySeed.initial
            }
            .buttonStyle(.bordered)
            Button(self.isAutorunning ? "실행 중…" : "자동 실행") {
                self.scenarioTask = Task {
                    await self.runScenario()
                }
            }
            .disabled(self.isAutorunning)
        }
    }
}

// MARK: - Method
private extension OverlayDemoView {
    func index(of id: String) -> Int? {
        self.overlays.firstIndex { $0.id == id }
    }

    /// 양 플랫폼에서 같은 순서로 오버레이를 바꿔 diff 로그를 비교한다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Overlay: 자동 실행 시작")
        guard await self.waitForMapReady() else {
            return
        }
        self.overlays = OverlaySeed.initial
        guard await Self.step("0 초기 4개") else {
            return
        }
        // 1. 형상만 변경: 폴리라인에 좌표 추가
        if let i = self.index(of: "line") {
            self.overlays[i].coordinates.append(MapCoordinate(latitude: 37.5720, longitude: 126.9850))
        }
        guard await Self.step("1 line 좌표 추가 → 갱신1(형상1)") else {
            return
        }
        // 2. 스타일만 변경: 점선 + 색
        if let i = self.index(of: "line") {
            self.overlays[i].dash = 10.0
            self.overlays[i].gap = 6.0
            self.overlays[i].strokeColor = OverlaySeed.red
        }
        guard await Self.step("2 line 점선·색 → 갱신1(스타일1)") else {
            return
        }
        // 3. 형상 + 스타일: 원 반경·채우기
        if let i = self.index(of: "circle") {
            self.overlays[i].radius = 400.0
            self.overlays[i].fillColor = MapColor(rgb: 0xE53935, alpha: 0.5)
        }
        guard await Self.step("3 circle 반경·채우기 → 갱신1(형상1, 스타일1)") else {
            return
        }
        // 4. 종류 변경: 같은 id의 폴리곤 → 폴리라인 (삭제 + 생성)
        if let i = self.index(of: "area") {
            self.overlays[i].kind = .polyline
        }
        guard await Self.step("4 area 폴리곤→폴리라인 → 생성1 삭제1") else {
            return
        }
        // 5. 잘못된 형상: 좌표 1개 폴리라인, 좌표 2개 폴리곤 → diff 없음 + 에러 로그 2건
        self.overlays.append(MapOverlay(id: "bad-line", kind: .polyline, coordinates: [MapCoordinate(latitude: 37.5666, longitude: 126.9784)]))
        self.overlays.append(MapOverlay(id: "bad-area", kind: .polygon, coordinates: [
            MapCoordinate(latitude: 37.5666, longitude: 126.9784),
            MapCoordinate(latitude: 37.5670, longitude: 126.9790)
        ]))
        guard await Self.step("5 잘못된 형상 2개 → 변화 없음 + 에러 2") else {
            return
        }
        // 6. 경로선 진척률 애니메이션 0 → 1 (0.1초 간격 10단계, 매번 갱신1(스타일1))
        logger.info("Overlay: 단계 6 route 진척률 0→1 (10회)")
        for step in 0...10 {
            if let i = self.index(of: "route") {
                self.overlays[i].progress = Double(step) / 10.0
            }
            guard await Self.wait(seconds: 0.1) else {
                return
            }
        }
        guard await Self.step("6 진척률 애니메이션 끝") else {
            return
        }
        // 7. 삭제
        self.overlays.removeAll { $0.id == "circle" }
        guard await Self.step("7 circle 삭제 → 삭제1") else {
            return
        }
        // 8. 원위치
        self.overlays = OverlaySeed.initial
        guard await Self.step("8 초기화") else {
            return
        }
        logger.info("Overlay: 자동 실행 끝")
    }

    func waitForMapReady() async -> Bool {
        var waited = 0
        while !self.mapState.isMapReady {
            guard waited < 50, await Self.wait(seconds: 0.1) else {
                logger.error("Overlay: 지도 준비 대기 실패")
                return false
            }
            waited += 1
        }
        return true
    }

    static func step(_ name: String) async -> Bool {
        logger.info("Overlay: 단계 \(name)")
        return await Self.wait(seconds: 1.0)
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Overlay: 자동 실행 취소 \(error)")
            return false
        }
    }
}
