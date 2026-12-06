import SwiftUI

/// M12 데모: 마커 1,000~5,000개와 SDK 클러스터링.
///
/// - 적용 시간은 플랫폼 `Perf(…)` 로그, 시나리오 단계는 `Perf:` 로그로 남긴다. 메모리는 밖에서(`footprint`, `dumpsys meminfo`) 잰다.
/// - 카메라 변경 이벤트 수를 프레임 수 대신 쓴다(같은 플랫폼 안에서만 비교, M12 결정 3).
/// - body에서 `changeEventCount`·`liveCamera`를 읽지 않는다. 읽으면 프레임마다 지도 뷰가 재평가된다(M4).
/// - iOS 실행 인자 `-performanceAutorun YES`로 자동 시나리오를 시작한다.
struct PerformanceDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState(initialCamera: MapCamera(target: MapCoordinate(latitude: 37.55, longitude: 126.975), zoom: 11.0))
    @State private var markers: [MapMarker] = []
    @State private var count = 0
    @State private var tintSeed = 0
    @State private var isClustered = false
    /// 클러스터링·인덱싱 줌을 10~16으로 제한(SDK ComplexBuilder).
    @State private var limitsZoom = false
    @State private var lastTapped = "-"
    @State private var isAutorunning = false
    @State private var autorunTask: Task<Void, Never>?
    @State private var hasAutorunOnAppear = false
    @AppStorage("performanceAutorun") private var autorunOnAppear = false
    private static let counts = [0, 1000, 3000, 5000]

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(state: self.mapState, markers: self.markers, clustering: self.clustering, onMarkerTap: { id in
                self.lastTapped = id
            })
        }
        .task {
            if self.autorunOnAppear && !self.hasAutorunOnAppear {
                self.hasAutorunOnAppear = true
                await self.runScenario()
            }
        }
        .onDisappear {
            self.autorunTask?.cancel()
            self.autorunTask = nil
        }
    }
}

// MARK: - View
private extension PerformanceDemoView {
    var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("마커 \(self.markers.count)개 · \(self.isClustered ? (self.limitsZoom ? "클러스터링(10~16)" : "클러스터링") : "개별") · 줌 \(Int(self.mapState.camera.zoom)) · 탭 \(self.lastTapped)")
                .font(.caption)
            HStack(spacing: 6) {
                ForEach(Self.counts, id: \.self) { value in
                    Button("\(value)") {
                        self.setMarkers(count: value)
                    }
                    .buttonStyle(.bordered)
                }
                Button(self.limitsZoom ? "줌 제한 끔" : "줌 제한") {
                    self.limitsZoom.toggle()
                    logger.info("Perf: 클러스터 줌 제한 \(self.limitsZoom)")
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)
            HStack(spacing: 6) {
                Button(self.isClustered ? "클러스터 끔" : "클러스터 켬") {
                    self.isClustered.toggle()
                    logger.info("Perf: 클러스터링 \(self.isClustered)")
                }
                .buttonStyle(.bordered)
                Button("색 변경") {
                    self.changeTint()
                }
                .buttonStyle(.bordered)
                // leaf 마커 탭 확인용: 첫 마커를 화면 가운데에 두고 클러스터링 최대 줌(16)보다 크게 확대한다.
                Button("첫 마커") {
                    if let first = self.markers.first {
                        self.mapState.move(to: MapCamera(target: first.coordinate, zoom: 18.0), animation: .none)
                    }
                }
                .buttonStyle(.bordered)
                Button("줌 애니") {
                    self.autorunTask?.cancel()
                    self.autorunTask = Task { @MainActor in
                        await self.measureAnimation()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(self.isAutorunning)
                Button(self.isAutorunning ? "실행 중" : "자동") {
                    self.autorunTask?.cancel()
                    self.autorunTask = Task { @MainActor in
                        await self.runScenario()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(self.isAutorunning)
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension PerformanceDemoView {
    var clustering: MapClustering? {
        guard self.isClustered else {
            return nil
        }
        var clustering = MapClustering()
        if self.limitsZoom {
            clustering.minZoom = 10
        }
        return clustering
    }

    func setMarkers(count: Int) {
        let start = Date()
        self.count = count
        self.markers = MapMarker.samples(count: count, tintSeed: self.tintSeed)
        logger.info("Perf: 마커 \(count)개 생성(공통 모델) \(Self.elapsedMs(since: start))ms")
    }

    func changeTint() {
        self.tintSeed += 1
        self.setMarkers(count: self.count)
    }

    /// 줌 14 → 11 → 14 애니메이션 동안 받은 카메라 변경 이벤트 수(프레임 수 대용).
    func measureAnimation() async {
        self.mapState.move(to: MapCamera(target: MapCoordinate(latitude: 37.55, longitude: 126.975), zoom: 14.0), animation: .none)
        guard await Self.wait(seconds: 1.5) else {
            return
        }
        let before = self.mapState.changeEventCount
        self.mapState.zoom(by: -3.0, duration: 1.5)
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        self.mapState.zoom(by: 3.0, duration: 1.5)
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        let events = self.mapState.changeEventCount - before
        logger.info("Perf: 줌 애니메이션 3초 이벤트 \(events)개 (마커 \(self.markers.count), \(self.isClustered ? "클러스터링" : "개별"))")
        self.mapState.move(to: MapCamera(target: MapCoordinate(latitude: 37.55, longitude: 126.975), zoom: 11.0), animation: .none)
    }

    /// 개별 → 클러스터링 순서로 0 / 1,000 / 5,000개를 올리고, 색 변경·줌 애니메이션·전체 제거를 잰다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Perf: 시나리오 시작")
        for isClustered in [false, true] {
            self.isClustered = isClustered
            self.setMarkers(count: 0)
            guard await Self.wait(seconds: 2.0) else {
                return
            }
            for count in [0, 1000, 5000] {
                logger.info("Perf: 단계 시작 \(isClustered ? "클러스터링" : "개별") \(count)개")
                self.setMarkers(count: count)
                guard await Self.wait(seconds: 4.0) else {
                    return
                }
                if count > 0 {
                    self.changeTint()
                    guard await Self.wait(seconds: 3.0) else {
                        return
                    }
                }
                await self.measureAnimation()
                guard await Self.wait(seconds: 2.0) else {
                    return
                }
            }
            self.setMarkers(count: 0)
            guard await Self.wait(seconds: 3.0) else {
                return
            }
        }
        self.isClustered = false
        logger.info("Perf: 시나리오 끝")
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Perf: 자동 실행 취소 \(error)")
            return false
        }
    }

    static func elapsedMs(since start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000.0).rounded())
    }
}
