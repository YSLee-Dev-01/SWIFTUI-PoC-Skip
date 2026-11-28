import SwiftUI

/// M11 데모: 백그라운드/포그라운드 전환과 지도 생성·해제 반복.
///
/// - 판정은 `Lifecycle(…)` 로그(생성·해제 수, 해제 후 weak 참조)와 프로세스 메모리(iOS `footprint`, Android `dumpsys meminfo`)로 한다.
/// - iOS 실행 인자 `-lifecycleAutorun YES`로 생성·해제 반복을 시작한다.
struct LifecycleDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()
    @State private var isMapShown = true
    @State private var cycleCount = 0
    @State private var isAutorunning = false
    @State private var autorunTask: Task<Void, Never>?
    @State private var hasAutorunOnAppear = false
    @AppStorage("lifecycleAutorun") private var autorunOnAppear = false
    @Environment(\.scenePhase) private var scenePhase
    private static let cycleTotal = 20

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            if self.isMapShown {
                NaverMapView(state: self.mapState)
                    .modifier(MapLifecycleLogger(name: "Lifecycle", state: self.mapState))
            } else {
                Text("지도 해제됨")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: self.scenePhase) { _, phase in
            let camera = self.mapState.camera
            logger.info("Lifecycle: scenePhase \(Self.describe(phase)) 위치 갱신 \(self.mapState.locationUpdateCount)회 카메라 \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
        }
        .task {
            if self.autorunOnAppear && !self.hasAutorunOnAppear {
                self.hasAutorunOnAppear = true
                await self.runCycles()
            }
        }
        .onDisappear {
            self.autorunTask?.cancel()
            self.autorunTask = nil
        }
    }
}

// MARK: - View
private extension LifecycleDemoView {
    var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("반복 \(self.cycleCount)/\(Self.cycleTotal) · 위치 \(self.mapState.locationTrackingMode.rawValue) 갱신 \(self.mapState.locationUpdateCount)회")
                .font(.caption)
            HStack(spacing: 6) {
                Button(self.isMapShown ? "지도 해제" : "지도 생성") {
                    self.isMapShown.toggle()
                }
                .buttonStyle(.bordered)
                Button("follow") {
                    self.mapState.setLocationTracking(.follow)
                }
                .buttonStyle(.bordered)
                Button("강남") {
                    self.mapState.move(to: MapCamera(target: MapCoordinate(latitude: 37.4979, longitude: 127.0276), zoom: 15.0))
                }
                .buttonStyle(.bordered)
                Button(self.isAutorunning ? "실행 중" : "반복") {
                    self.autorunTask = Task {
                        await self.runCycles()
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
private extension LifecycleDemoView {
    /// 지도를 `cycleTotal`번 해제했다가 다시 만든다. 끝나면 지도를 표시한 상태로 둔다.
    func runCycles() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Lifecycle: 반복 시작 \(Self.cycleTotal)회")
        self.cycleCount = 0
        for index in 1...Self.cycleTotal {
            self.isMapShown = false
            guard await Self.wait(seconds: 1.0) else {
                return
            }
            self.isMapShown = true
            self.cycleCount = index
            guard await Self.wait(seconds: 1.5) else {
                return
            }
        }
        // 마지막 해제 확인 로그(1~1.5초 뒤)를 기다린다.
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        logger.info("Lifecycle: 반복 끝 \(Self.cycleTotal)회")
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Lifecycle: 자동 실행 취소 \(error)")
            return false
        }
    }

    /// Kotlin에서 enum `String(describing:)`이 기대와 다를 수 있어 직접 만든다(M3).
    static func describe(_ phase: ScenePhase) -> String {
        switch phase {
        case .active:
            return "active"
        case .inactive:
            return "inactive"
        case .background:
            return "background"
        @unknown default:
            return "unknown"
        }
    }
}
