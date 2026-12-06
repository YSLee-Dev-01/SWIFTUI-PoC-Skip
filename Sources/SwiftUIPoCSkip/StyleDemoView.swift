import SwiftUI

/// M9 데모: 지도 유형·레이어·야간 모드·SDK UI 컨트롤.
///
/// 지도는 전체 화면(기본 `ignoresSafeArea`)으로 두어, 컨트롤이 탭바·홈 인디케이터에 가려지는지 함께 본다.
/// iOS는 실행 인자 `-styleDemoAutorun YES`로 자동 실행 시나리오를 시작한다.
struct StyleDemoView: View {
    // MARK: - Properties
    @State private var appearance = StyleDemoView.initialAppearance
    @State private var isAutorunning = false
    @State private var scenarioTask: Task<Void, Never>?
    /// 검증 자동화용(iOS launch arg `-styleDemoAutorun YES`). `.task`로 시작한 실행은 뷰가 사라지면 SwiftUI가 취소한다.
    @AppStorage("styleDemoAutorun") private var autorunOnAppear = false

    static let initialAppearance = MapAppearance(controls: MapControls.all)

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.typeRow
                .padding(.horizontal)
                .padding(.top, 8)
            self.layerRow
                .padding(.horizontal)
                .padding(.vertical, 6)
            NaverMapView(appearance: self.appearance)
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
private extension StyleDemoView {
    var typeRow: some View {
        HStack(spacing: 8) {
            Picker("유형", selection: self.$appearance.mapType) {
                ForEach(MapType.allCases) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.menu)
            Picker("야간", selection: self.$appearance.nightMode) {
                ForEach(MapNightMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Button(self.isAutorunning ? "실행 중" : "자동") {
                self.scenarioTask = Task { @MainActor in
                    await self.runScenario()
                }
            }
            .font(.caption)
            .disabled(self.isAutorunning)
        }
    }

    var layerRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button(self.appearance.controls == MapControls.all ? "컨트롤 끄기" : "컨트롤 켜기") {
                    self.appearance.controls = self.appearance.controls == MapControls.all ? MapControls() : MapControls.all
                }
                .font(.caption)
                .buttonStyle(.borderedProminent)
                ForEach(MapLayerGroup.allCases) { group in
                    Button(group.rawValue) {
                        self.toggle(group)
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .tint(self.appearance.layers.contains(group) ? Color.blue : Color.gray)
                }
            }
        }
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension StyleDemoView {
    func toggle(_ group: MapLayerGroup) {
        if self.appearance.layers.contains(group) {
            self.appearance.layers.remove(group)
        } else {
            self.appearance.layers.insert(group)
        }
    }

    /// 양 플랫폼에서 같은 순서로 모양을 바꾼다. 단계마다 4초 머물러 스크린샷을 찍을 수 있게 한다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Style: 자동 실행 시작")
        let base = StyleDemoView.initialAppearance
        var steps: [(String, MapAppearance)] = []
        steps.append(("0 basic + 컨트롤 전체", base))
        var navi = base
        navi.mapType = .navi
        steps.append(("1 navi", navi))
        var naviNight = navi
        naviNight.nightMode = .on
        steps.append(("2 navi + night", naviNight))
        var basicNight = base
        basicNight.nightMode = .on
        steps.append(("3 basic + night", basicNight))
        var satellite = base
        satellite.mapType = .satellite
        steps.append(("4 satellite", satellite))
        var hybrid = base
        hybrid.mapType = .hybrid
        steps.append(("5 hybrid", hybrid))
        var terrain = base
        terrain.mapType = .terrain
        terrain.layers = [.building, .mountain]
        steps.append(("6 terrain + mountain", terrain))
        var naviHybridNight = base
        naviHybridNight.mapType = .naviHybrid
        naviHybridNight.nightMode = .on
        steps.append(("7 naviHybrid + night", naviHybridNight))
        var traffic = base
        traffic.layers = [.building, .traffic, .transit, .bicycle]
        steps.append(("8 basic + traffic·transit·bicycle", traffic))
        var cadastral = base
        cadastral.layers = [.cadastral]
        steps.append(("9 basic + cadastral, building 끔", cadastral))
        var none = base
        none.mapType = .none
        steps.append(("10 none", none))
        var noControls = base
        noControls.controls = MapControls()
        steps.append(("11 컨트롤 끔", noControls))
        var system = base
        system.mapType = .navi
        system.nightMode = .system
        steps.append(("12 navi + night system", system))
        for (name, appearance) in steps {
            self.appearance = appearance
            logger.info("Style: 단계 \(name)")
            guard await Self.wait(seconds: 4.0) else {
                return
            }
        }
        logger.info("Style: 자동 실행 끝")
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Style: 자동 실행 취소 \(error)")
            return false
        }
    }
}
