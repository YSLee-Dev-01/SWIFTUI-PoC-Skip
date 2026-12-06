import SwiftUI

/// Lab 목록에서 push하는 화면 (M10, M11 `lifecycle`, M12 `performance`, M14 `abc`, D1 `database`, D2 `places`, D3 `placeMap`, D4 `dbPerf` 추가).
enum LabRoute: String, CaseIterable, Identifiable {
    case location
    case style
    case zstack
    case sheet
    case scroll
    case nested
    case lifecycle
    case performance
    case abc
    case database
    case places
    case placeMap
    case dbPerf

    // MARK: - Properties
    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .location:
            return "현위치 (M8)"
        case .style:
            return "지도 모양 (M9)"
        case .zstack:
            return "ZStack 오버레이 UI"
        case .sheet:
            return "sheet 안의 지도"
        case .scroll:
            return "ScrollView 안의 지도"
        case .nested:
            return "지도 화면 연속 push"
        case .lifecycle:
            return "생명주기·해제 반복 (M11)"
        case .performance:
            return "마커 1,000개 이상·클러스터링 (M12)"
        case .abc:
            return "Android 구현 A/B/C 비교 (M14)"
        case .database:
            return "로컬 DB SkipSQL (D1)"
        case .places:
            return "DB → 화면 갱신 (D2)"
        case .placeMap:
            return "DB 장소 ↔ 지도 (D3)"
        case .dbPerf:
            return "DB 성능·동시성 (D4)"
        }
    }
}

/// NavigationStack 경로 한 칸. `nested`는 깊이를 함께 가진다.
struct LabDestination: Hashable {
    var route: LabRoute
    var depth = 1
}

/// M10: 지도 화면들을 `NavigationStack(path:)`로 push/pop한다.
struct LabView: View {
    // MARK: - Properties
    @State private var path: [LabDestination] = []
    @State private var isAutorunning = false
    @State private var autorunTask: Task<Void, Never>?
    /// 실행 인자로 시작한 자동 실행은 한 번만 돈다(인자 도메인은 덮어쓸 수 없어 플래그로 막는다).
    @State private var hasAutorunOnAppear = false
    @AppStorage("labRoute") private var initialRoute = ""
    /// 검증 자동화용(iOS 실행 인자 `-nestedAutorun YES`).
    @AppStorage("nestedAutorun") private var nestedAutorunOnAppear = false

    // MARK: - View
    var body: some View {
        NavigationStack(path: self.$path) {
            List {
                ForEach(LabRoute.allCases) { route in
                    NavigationLink(value: LabDestination(route: route)) {
                        Text(route.title)
                    }
                }
                Button(self.isAutorunning ? "실행 중…" : "push/pop 자동 실행") {
                    self.autorunTask = Task { @MainActor in
                        await self.runNestedScenario()
                    }
                }
                .disabled(self.isAutorunning)
            }
            .navigationTitle("Lab")
            .navigationDestination(for: LabDestination.self) { destination in
                self.screen(for: destination)
            }
        }
        .onAppear {
            if let route = LabRoute(rawValue: self.initialRoute) {
                self.path = [LabDestination(route: route)]
                self.initialRoute = ""
            }
        }
        .task {
            if self.nestedAutorunOnAppear && !self.hasAutorunOnAppear {
                self.hasAutorunOnAppear = true
                await self.runNestedScenario()
            }
        }
        .onDisappear {
            self.autorunTask?.cancel()
            self.autorunTask = nil
        }
    }
}

// MARK: - View
private extension LabView {
    @ViewBuilder
    func screen(for destination: LabDestination) -> some View {
        switch destination.route {
        case .location:
            LocationDemoView()
        case .style:
            StyleDemoView()
        case .zstack:
            ZStackDemoView()
        case .sheet:
            SheetDemoView()
        case .scroll:
            ScrollDemoView()
        case .nested:
            NestedMapDemoView(depth: destination.depth) {
                self.path.append(LabDestination(route: .nested, depth: destination.depth + 1))
            } onPopToRoot: {
                self.path.removeAll()
            }
        case .lifecycle:
            LifecycleDemoView()
        case .performance:
            PerformanceDemoView()
        case .abc:
            AbcDemoView()
        case .database:
            DatabaseDemoView()
        case .places:
            PlaceListDemoView()
        case .placeMap:
            PlaceMapDemoView()
        case .dbPerf:
            DatabasePerfView()
        }
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension LabView {
    /// 지도 화면을 3단계 push한 뒤 하나씩 pop한다. 각 단계 사이에 지도 준비·해제 로그가 나온다.
    func runNestedScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Compose: push/pop 자동 실행 시작")
        self.path = []
        for depth in 1...3 {
            guard await Self.wait(seconds: 3.0) else {
                return
            }
            self.path.append(LabDestination(route: .nested, depth: depth))
            logger.info("Compose: push depth=\(depth) (경로 \(self.path.count))")
        }
        for _ in 1...3 {
            guard await Self.wait(seconds: 3.0) else {
                return
            }
            // 대기 중에 사용자가 직접 pop했을 수 있다(빈 경로에서 removeLast는 크래시).
            guard !self.path.isEmpty else {
                logger.info("Compose: 경로가 이미 비어 있음 → pop 생략")
                break
            }
            self.path.removeLast()
            logger.info("Compose: pop (경로 \(self.path.count))")
        }
        guard await Self.wait(seconds: 2.0) else {
            return
        }
        logger.info("Compose: push/pop 자동 실행 끝")
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Compose: 자동 실행 취소 \(error)")
            return false
        }
    }
}
