import SwiftUI

/// M3 데모용 카메라 프리셋.
struct CameraPreset: Identifiable {
    let name: String
    let camera: MapCamera

    // MARK: - Properties
    var id: String {
        self.name
    }

    static let all: [CameraPreset] = [
        CameraPreset(name: "시청", camera: MapCamera.seoulCityHall),
        CameraPreset(name: "강남역", camera: MapCamera(target: MapCoordinate(latitude: 37.4979, longitude: 127.0276), zoom: 16.0)),
        CameraPreset(name: "해운대", camera: MapCamera(target: MapCoordinate(latitude: 35.1587, longitude: 129.1604), zoom: 14.0)),
        CameraPreset(name: "제주공항", camera: MapCamera(target: MapCoordinate(latitude: 33.5104, longitude: 126.4914), zoom: 12.0))
    ]
}

/// M3·M4 데모: Swift 상태(`NaverMapState`)에서 카메라를 이동·줌·애니메이션으로 제어하고(M3),
/// 지도에서 올라온 현재 카메라(실시간 / idle)·원인을 표시한다(M4).
///
/// 컨트롤은 지도 위 `VStack`에 둔다(지도 위 overlay는 M10 범위).
/// 시뮬레이터 자동 검증용으로 "자동 실행" 시나리오가 있다. iOS는 실행 인자 `-cameraDemoAutorun YES`로도 시작한다.
struct CameraDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()
    @State private var animation = MapCameraAnimation.easing
    @State private var isAutorunning = false
    @AppStorage("cameraDemoAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            NaverMapView(state: self.mapState)
        }
        .task {
            if self.autorunOnAppear {
                await self.runScenario()
            }
        }
    }
}

// MARK: - View
private extension CameraDemoView {
    var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(CameraPreset.all) { preset in
                    Button(preset.name) {
                        self.mapState.move(to: preset.camera, animation: self.animation)
                    }
                    .buttonStyle(.bordered)
                }
            }
            HStack(spacing: 8) {
                Picker("Animation", selection: self.$animation) {
                    ForEach(MapCameraAnimation.allCases) { animation in
                        Text(animation.rawValue).tag(animation)
                    }
                }
                .pickerStyle(.segmented)
                Button("−") {
                    self.mapState.zoom(by: -1.0, animation: self.animation)
                }
                .buttonStyle(.bordered)
                Button("+") {
                    self.mapState.zoom(by: 1.0, animation: self.animation)
                }
                .buttonStyle(.bordered)
            }
            CameraStatusView(state: self.mapState)
            HStack {
                Text(self.commandCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(self.isAutorunning ? "실행 중…" : "자동 실행") {
                    Task { @MainActor in
                        await self.runScenario()
                    }
                }
                .font(.caption)
                .disabled(self.isAutorunning)
            }
        }
    }

    var commandCaption: String {
        guard let command = self.mapState.cameraCommand else {
            return "명령 없음 (초기 카메라: 시청 z14)"
        }
        return "명령 #\(command.id) · \(command.animation.rawValue) \(command.duration)s"
    }
}

// MARK: - Method
/// `@MainActor`: Skip(Android)은 View의 격리 없는 `async` 메서드를 백그라운드(`Async.run`)에서 돌린다 → 메인으로 고정한다(CLAUDE.md [D4]).
@MainActor
private extension CameraDemoView {
    /// 양 플랫폼에서 같은 순서로 명령을 보내 로그(완료/취소 시점의 카메라)를 비교한다.
    /// 대기 중 Task가 취소되면(화면 이탈 등) 남은 단계를 실행하지 않고 끝낸다.
    func runScenario() async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        logger.info("Camera: 자동 실행 시작")
        let presets = CameraPreset.all
        // 0. 지도(플랫폼 뷰)가 만들어지기 전에 보낸 명령은 재생하지 않으므로 준비 신호를 기다린다(M4: isMapReady).
        guard await self.waitForMapReady() else { return }
        // 1. easing 이동
        self.mapState.move(to: presets[1].camera, animation: .easing, duration: 1.0)
        guard await Self.wait(seconds: 2.0) else { return }
        // 2. 먼 거리 fly — 실시간 이벤트 수를 측정한다(M4 비용).
        let countBeforeFly = self.mapState.changeEventCount
        self.mapState.move(to: presets[2].camera, animation: .fly, duration: 2.0)
        guard await Self.wait(seconds: 3.0) else { return }
        logger.info("Camera: fly 2s 동안 changing 이벤트 \(self.mapState.changeEventCount - countBeforeFly)회")
        // 3. 줌 +2 linear
        self.mapState.zoom(by: 2.0, animation: .linear, duration: 0.5)
        guard await Self.wait(seconds: 1.5) else { return }
        // 4. 애니메이션 없이 즉시 이동
        self.mapState.move(to: presets[3].camera, animation: .none, duration: 0.0)
        guard await Self.wait(seconds: 1.0) else { return }
        // 5. 애니메이션 도중 새 명령 → 이전 명령 취소 확인
        self.mapState.move(to: presets[0].camera, animation: .linear, duration: 3.0)
        guard await Self.wait(seconds: 0.5) else { return }
        self.mapState.move(to: presets[1].camera, animation: .easing, duration: 1.0)
        guard await Self.wait(seconds: 2.0) else { return }
        // 6. 원위치
        self.mapState.move(to: presets[0].camera, animation: .none, duration: 0.0)
        logger.info("Camera: 자동 실행 끝")
    }

    /// 지도 준비를 최대 5초 기다린다. 준비되면 true.
    func waitForMapReady() async -> Bool {
        var waited = 0
        while !self.mapState.isMapReady {
            guard waited < 50, await Self.wait(seconds: 0.1) else {
                logger.error("Camera: 지도 준비 대기 실패(\(waited * 100)ms)")
                return false
            }
            waited += 1
        }
        logger.info("Camera: 지도 준비 확인(대기 \(waited * 100)ms)")
        return true
    }

    /// 대기에 성공하면 true, Task가 취소되면 false.
    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("Camera: 자동 실행 취소 \(error)")
            return false
        }
    }
}

/// M4: 지도 → Swift 상태 표시. `liveCamera`는 프레임마다 바뀌므로 이 작은 뷰에서만 읽는다(부모 재평가 최소화).
struct CameraStatusView: View {
    // MARK: - Properties
    let state: NaverMapState

    // MARK: - View
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("live \(Self.format(self.state.liveCamera)) · 이벤트 \(self.state.changeEventCount)")
            Text("idle \(Self.format(self.state.camera))")
            Text("\(self.state.isMoving ? "이동 중" : "정지") · 원인 \(self.state.lastChangeReason?.rawValue ?? "-") · \(self.state.isMapReady ? "ready" : "not ready")")
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Method
private extension CameraStatusView {
    static func format(_ camera: MapCamera) -> String {
        let lat = (camera.target.latitude * 10000.0).rounded() / 10000.0
        let lng = (camera.target.longitude * 10000.0).rounded() / 10000.0
        let zoom = (camera.zoom * 100.0).rounded() / 100.0
        return "\(lat), \(lng) z\(zoom)"
    }
}
