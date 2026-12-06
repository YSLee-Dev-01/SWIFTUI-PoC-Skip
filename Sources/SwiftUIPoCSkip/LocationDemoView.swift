import SwiftUI

/// M8 데모: 현위치 모드 전환과 권한 요청 흐름.
///
/// 검증할 때는 시뮬레이터·에뮬레이터 위치를 서울시청이 아닌 곳(예: 강남역)으로 둔다. 그래야 follow로 카메라가 따라가는 것이 보인다.
/// iOS는 실행 인자 `-locationDemoAutorun YES`로 자동 실행 시나리오를 시작한다.
struct LocationDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()
    @State private var isAutorunning = false
    @State private var scenarioTask: Task<Void, Never>?
    @AppStorage("locationDemoAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.statusPanel
                .padding(.horizontal)
                .padding(.top, 8)
            self.modeButtons
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(state: self.mapState)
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
private extension LocationDemoView {
    var statusPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("권한 \(self.mapState.locationAuthorization.rawValue) · 모드 \(self.mapState.locationTrackingMode.rawValue)")
                .font(.caption)
            Text(self.locationText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var modeButtons: some View {
        HStack(spacing: 6) {
            ForEach(MapLocationTrackingMode.allCases) { mode in
                Button(mode.rawValue) {
                    self.mapState.setLocationTracking(mode)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
            Spacer()
            Button("시청") {
                self.mapState.move(to: MapCamera.seoulCityHall)
            }
            .font(.caption)
            Button(self.isAutorunning ? "실행 중" : "자동") {
                self.scenarioTask = Task { @MainActor in
                    await self.runScenario()
                }
            }
            .font(.caption)
            .disabled(self.isAutorunning)
        }
    }

    var locationText: String {
        guard let location = self.mapState.userLocation else {
            return "위치 없음 · 갱신 0회"
        }
        let lat = (location.coordinate.latitude * 100000.0).rounded() / 100000.0
        let lng = (location.coordinate.longitude * 100000.0).rounded() / 100000.0
        return "위치 \(lat), \(lng) · ±\(Int(location.accuracy))m · 갱신 \(self.mapState.locationUpdateCount)회"
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension LocationDemoView {
    /// 양 플랫폼에서 같은 순서로 모드를 바꿔 로그를 비교한다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Location: 자동 실행 시작")
        guard await self.waitForMapReady() else {
            return
        }
        self.logSnapshot("0 시작")
        // 1. follow: 권한이 없으면 요청 → 허용되면 카메라가 현위치로 이동. 권한 창 응답을 최대 30초 기다린다.
        self.mapState.setLocationTracking(.follow)
        var waited = 0
        while self.mapState.locationAuthorization == .notDetermined && waited < 300 {
            guard await Self.wait(seconds: 0.1) else {
                return
            }
            waited += 1
        }
        // 첫 위치를 최대 15초 기다린다(Android는 허용 직후 첫 fix까지 4초 넘게 걸렸다). 그 뒤 follow 카메라 이동을 2초 기다린다.
        waited = 0
        while self.mapState.locationAuthorization == .granted && self.mapState.userLocation == nil && waited < 150 {
            guard await Self.wait(seconds: 0.1) else {
                return
            }
            waited += 1
        }
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        self.logSnapshot("1 follow 요청 후")
        // 2. API로 카메라 이동 → SDK가 noFollow로 바꾼다
        self.mapState.move(to: MapCamera.seoulCityHall, animation: .none, duration: 0.0)
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        self.logSnapshot("2 카메라 이동 후 (noFollow 기대)")
        // 3. face
        self.mapState.setLocationTracking(.face)
        guard await Self.wait(seconds: 3.0) else {
            return
        }
        self.logSnapshot("3 face 요청 후")
        // 4. noFollow
        self.mapState.setLocationTracking(.noFollow)
        guard await Self.wait(seconds: 1.0) else {
            return
        }
        self.logSnapshot("4 noFollow 요청 후")
        // 5. none
        self.mapState.setLocationTracking(.none)
        guard await Self.wait(seconds: 1.0) else {
            return
        }
        self.logSnapshot("5 none 요청 후")
        logger.info("Location: 자동 실행 끝")
    }

    func logSnapshot(_ name: String) {
        let camera = self.mapState.camera
        logger.info("Location: 단계 \(name) 권한=\(self.mapState.locationAuthorization.rawValue) 모드=\(self.mapState.locationTrackingMode.rawValue) 갱신=\(self.mapState.locationUpdateCount) 카메라 \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
    }

    func waitForMapReady() async -> Bool {
        var waited = 0
        while !self.mapState.isMapReady {
            guard waited < 50, await Self.wait(seconds: 0.1) else {
                logger.error("Location: 지도 준비 대기 실패")
                return false
            }
            waited += 1
        }
        return true
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Location: 자동 실행 취소 \(error)")
            return false
        }
    }
}
