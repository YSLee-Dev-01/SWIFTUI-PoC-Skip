import SwiftUI

/// M14: Android 지도 구현 방식(CLAUDE.md 5절 A/B/C안).
enum MiniMapVariant: String, CaseIterable, Identifiable {
    /// transpiled Swift(`#if SKIP`)에서 `AndroidView`로 `MapView`를 감싼다.
    case a
    /// Kotlin `@Composable`(`Skip/MiniNaverMapB.kt`)을 Swift에서 호출한다.
    case b
    /// 비공식 Compose 래퍼 `naver-map-compose`를 transpiled Swift에서 호출한다.
    case c

    // MARK: - Properties
    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .a:
            return "A Swift"
        case .b:
            return "B Kotlin"
        case .c:
            return "C 라이브러리"
        }
    }
}

/// M14 데모: 같은 기능의 최소 지도를 A/B/C 세 방식으로 만들어 비교한다.
///
/// - 기능 범위(세 방식 공통): 지도 표시 + 생명주기 전달, 초기 카메라, 카메라 이동 명령(토큰), 마커 추가·삭제·갱신, 마커 탭 → Swift, 카메라 idle → Swift.
/// - iOS에는 A/B/C 구분이 없어 기존 `NaverMapView`로 같은 시나리오를 돌린다(비교 기준).
/// - iOS 실행 인자 `-abcAutorun YES`로 자동 시나리오를 시작한다. Android는 "자동" 버튼으로 A → B → C를 차례로 돈다.
struct AbcDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState(initialCamera: MapCamera.seoulCityHall)
    @State private var variant = MiniMapVariant.a
    @State private var markers: [MapMarker] = AbcDemoView.baseMarkers
    @State private var lastIdle = "-"
    @State private var lastTapped = "-"
    @State private var isAutorunning = false
    @State private var autorunTask: Task<Void, Never>?
    @State private var hasAutorunOnAppear = false
    @AppStorage("abcAutorun") private var autorunOnAppear = false
    static let gangnam = MapCamera(target: MapCoordinate(latitude: 37.4979, longitude: 127.0276), zoom: 15.0)
    static let extraMarker = MapMarker(id: "extra", coordinate: MapCoordinate(latitude: 37.5610, longitude: 126.9700), caption: "추가", tint: 0x43A047)
    /// `center`는 초기 카메라 중심에 둔다(탭 자동화: 지도 중앙 조금 위를 누르면 이 마커가 눌린다).
    static let baseMarkers: [MapMarker] = [
        MapMarker(id: "center", coordinate: MapCoordinate(latitude: 37.5666, longitude: 126.9784), caption: "시청", tint: 0xE53935),
        MapMarker(id: "east", coordinate: MapCoordinate(latitude: 37.5700, longitude: 126.9920), caption: "종각", tint: 0x1E88E5)
    ]

    // MARK: - View
    var body: some View {
        VStack(spacing: 0) {
            self.controls
                .padding(.horizontal)
                .padding(.vertical, 8)
            self.map
                .id(self.variant)
        }
        .task {
            if self.autorunOnAppear && !self.hasAutorunOnAppear {
                self.hasAutorunOnAppear = true
                await self.runScenario(variants: [self.variant])
            }
        }
        .onDisappear {
            self.autorunTask?.cancel()
            self.autorunTask = nil
        }
    }
}

// MARK: - View
private extension AbcDemoView {
    var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("방식 \(self.variant.title) · 마커 \(self.markers.count)개 · 탭 \(self.lastTapped)")
                .font(.caption)
            Text("idle \(self.lastIdle)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(MiniMapVariant.allCases) { item in
                    Button(item.title) {
                        self.select(item)
                    }
                    .buttonStyle(.bordered)
                    .disabled(self.isAutorunning)
                }
                Button(self.isAutorunning ? "실행 중" : "자동") {
                    self.autorunTask = Task {
                        #if SKIP
                        await self.runScenario(variants: MiniMapVariant.allCases)
                        #else
                        await self.runScenario(variants: [self.variant])
                        #endif
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(self.isAutorunning)
            }
        }
    }

    @ViewBuilder
    var map: some View {
        #if SKIP
        MiniMapView(variant: self.variant, initialCamera: self.mapState.initialCamera, markers: self.markers, cameraCommand: self.mapState.cameraCommand, onMarkerTap: { id in
            self.handleTap(id)
        }, onCameraIdle: { camera in
            self.handleIdle(camera)
        })
        #else
        NaverMapView(state: self.mapState, markers: self.markers, ignoresSafeArea: false, onMarkerTap: { id in
            self.handleTap(id)
        })
        .onChange(of: self.mapState.camera) { _, camera in
            self.handleIdle(camera)
        }
        #endif
    }
}

// MARK: - Method
private extension AbcDemoView {
    func select(_ item: MiniMapVariant) {
        self.variant = item
        self.markers = Self.baseMarkers
        self.lastIdle = "-"
        self.lastTapped = "-"
        logger.info("ABC: 방식 선택 \(item.title)")
    }

    func handleTap(_ id: String) {
        self.lastTapped = id
        logger.info("ABC(\(self.variant.rawValue)): 마커 탭 id=\(id)")
    }

    func handleIdle(_ camera: MapCamera) {
        let description = describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom)
        self.lastIdle = description
        logger.info("ABC(\(self.variant.rawValue)): idle \(description)")
    }

    /// 방식마다 같은 순서로 명령을 보낸다. 끝나면 초기 카메라로 돌아가 탭 자동화를 기다린다.
    func runScenario(variants: [MiniMapVariant]) async {
        guard !self.isAutorunning else {
            return
        }
        self.isAutorunning = true
        defer {
            self.isAutorunning = false
        }
        for item in variants {
            self.select(item)
            logger.info("ABC(\(item.rawValue)): 시나리오 시작")
            guard await Self.wait(seconds: 3.0) else {
                return
            }
            logger.info("ABC(\(item.rawValue)): 1 강남역 easing 1s")
            self.mapState.move(to: Self.gangnam, animation: .easing, duration: 1.0)
            guard await Self.wait(seconds: 2.5) else {
                return
            }
            logger.info("ABC(\(item.rawValue)): 2 마커 추가")
            self.markers.append(Self.extraMarker)
            guard await Self.wait(seconds: 1.0) else {
                return
            }
            logger.info("ABC(\(item.rawValue)): 3 마커 갱신(캡션·위치) + 삭제(east)")
            var next = self.markers.filter { $0.id != "east" }
            if let index = next.firstIndex(where: { $0.id == "extra" }) {
                next[index].caption = "추가*"
                next[index].coordinate = MapCoordinate(latitude: 37.5620, longitude: 126.9720)
            }
            self.markers = next
            guard await Self.wait(seconds: 1.0) else {
                return
            }
            logger.info("ABC(\(item.rawValue)): 4 시청 none")
            self.mapState.move(to: MapCamera.seoulCityHall, animation: .none, duration: 0.0)
            guard await Self.wait(seconds: 2.0) else {
                return
            }
            logger.info("ABC(\(item.rawValue)): 시나리오 끝 마커=\(self.markers.map { $0.id }.joined(separator: ","))")
            guard await Self.wait(seconds: 6.0) else {
                return
            }
        }
    }

    static func wait(seconds: Double) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            return true
        } catch {
            logger.info("ABC: 자동 실행 취소 \(error)")
            return false
        }
    }
}
