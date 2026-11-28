import SwiftUI

// M10 데모 화면들. 터치는 시뮬레이터(idb)·에뮬레이터(adb)에서 실제로 넣고, 결과는 `Compose:` 로그와 카메라 원인 로그로 판정한다.

/// 지도 준비·해제를 화면 이름과 함께 로그로 남긴다(같은 로그를 여러 화면이 내므로 구분용).
struct MapLifecycleLogger: ViewModifier {
    // MARK: - Properties
    let name: String
    let state: NaverMapState

    // MARK: - View
    func body(content: Content) -> some View {
        content
            .onAppear {
                logger.info("Compose: \(self.name) 화면 나타남")
            }
            .onDisappear {
                logger.info("Compose: \(self.name) 화면 사라짐")
            }
            .onChange(of: self.state.isMapReady) { _, isReady in
                let camera = self.state.camera
                logger.info("Compose: \(self.name) 지도 \(isReady ? "준비" : "해제") \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
            }
    }
}

// Skip은 `View` 확장 함수를 접근 제어와 상관없이 Kotlin `public`으로 내보내, internal 타입(`NaverMapState`)을 받으면 컴파일 에러가 난다(M10).
// 그래서 확장 함수 대신 `.modifier(MapLifecycleLogger(...))`를 직접 쓴다.

// MARK: - ZStack
/// 전체 화면 지도 위에 SwiftUI 카드·버튼을 겹친다. 버튼 탭 / 카드 배경 탭 / 빈 지도 탭이 각각 어디로 가는지 본다.
struct ZStackDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()
    @State private var lastEvent = "-"
    private let markers = [MapMarker(id: "z", coordinate: MapCoordinate(latitude: 37.5666, longitude: 126.9784), caption: "시청", tint: 0xE53935)]

    // MARK: - View
    var body: some View {
        ZStack(alignment: .top) {
            NaverMapView(state: self.mapState, markers: self.markers, onMarkerTap: { id in
                self.record("마커 탭 \(id)")
            }, onMapTap: { _ in
                self.record("지도 탭")
            })
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("카드 배경(버튼 아님)")
                            .font(.caption)
                        Text("마지막: \(self.lastEvent)")
                            .font(.caption2)
                    }
                    Spacer()
                    Button("강남") {
                        self.record("버튼 강남")
                        self.mapState.move(to: MapCamera(target: MapCoordinate(latitude: 37.4979, longitude: 127.0276), zoom: 15.0))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(Color.white.opacity(0.92))
                .cornerRadius(12)
                // 카드 배경의 터치가 아래 지도로 넘어가지 않게 한다. iOS는 원래 막히지만,
                // Android(Compose)는 포인터 입력이 없는 뷰의 터치를 아래 형제(AndroidView 지도)로 넘긴다(M10 실측).
                // `.contentShape`는 Skip 미지원이라 쓰지 않는다(배경이 있어 iOS는 탭 영역이 카드 전체다).
                .onTapGesture {
                    self.record("카드 배경 탭(소비)")
                }
                Spacer()
                HStack(spacing: 12) {
                    Button("줌 +") {
                        self.record("버튼 줌+")
                        self.mapState.zoom(by: 1.0)
                    }
                    Button("줌 -") {
                        self.record("버튼 줌-")
                        self.mapState.zoom(by: -1.0)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .navigationTitle("ZStack")
        .modifier(MapLifecycleLogger(name: "ZStack", state: self.mapState))
    }
}

// MARK: - Method
private extension ZStackDemoView {
    func record(_ event: String) {
        self.lastEvent = event
        logger.info("Compose: ZStack \(event)")
    }
}

// MARK: - Sheet
/// 화면에 지도 하나, sheet 안에 지도 하나. sheet 안 지도에서 아래로 드래그할 때 지도/시트 중 누가 이기는지 본다.
struct SheetDemoView: View {
    // MARK: - Properties
    @State private var mainState = NaverMapState()
    @State private var sheetState = NaverMapState(initialCamera: MapCamera(target: MapCoordinate(latitude: 35.1587, longitude: 129.1604), zoom: 13.0))
    @State private var isSheetPresented = false

    // MARK: - View
    var body: some View {
        VStack(spacing: 8) {
            Button("지도 sheet 열기") {
                logger.info("Compose: sheet 열기")
                self.isSheetPresented = true
            }
            .buttonStyle(.borderedProminent)
            NaverMapView(state: self.mainState, ignoresSafeArea: false)
        }
        .navigationTitle("Sheet")
        .modifier(MapLifecycleLogger(name: "Sheet 본문", state: self.mainState))
        .sheet(isPresented: self.$isSheetPresented) {
            VStack(spacing: 8) {
                Text("sheet 안의 지도 (해운대)")
                    .font(.headline)
                    .padding(.top, 12)
                NaverMapView(state: self.sheetState, ignoresSafeArea: false)
            }
            .presentationDetents([.medium, .large])
            .modifier(MapLifecycleLogger(name: "Sheet 안", state: self.sheetState))
        }
    }
}

// MARK: - Scroll
/// 세로 ScrollView 가운데에 높이 300 지도. 지도 위 세로 드래그가 지도/스크롤 중 어디로 가는지 본다.
struct ScrollDemoView: View {
    // MARK: - Properties
    @State private var mapState = NaverMapState()

    // MARK: - View
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<6) { index in
                    Text("위 행 \(index)")
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .padding(.horizontal)
                }
                NaverMapView(state: self.mapState, ignoresSafeArea: false)
                    .frame(height: 300)
                ForEach(0..<16) { index in
                    Text("아래 행 \(index)")
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .padding(.horizontal)
                }
            }
        }
        .navigationTitle("Scroll")
        .modifier(MapLifecycleLogger(name: "Scroll", state: self.mapState))
    }
}

// MARK: - Nested
/// 지도 화면을 연속으로 push한다. 깊이마다 다른 초기 카메라를 쓰고, "강남으로"로 카메라를 바꾼 뒤 push/pop해 유지 여부를 본다.
struct NestedMapDemoView: View {
    // MARK: - Properties
    let depth: Int
    let onPush: () -> Void
    let onPopToRoot: () -> Void
    @State private var mapState: NaverMapState

    // MARK: - Init
    init(depth: Int, onPush: @escaping () -> Void, onPopToRoot: @escaping () -> Void) {
        self.depth = depth
        self.onPush = onPush
        self.onPopToRoot = onPopToRoot
        let zoom = 11.0 + Double(depth)
        self._mapState = State(initialValue: NaverMapState(initialCamera: MapCamera(target: MapCamera.seoulCityHall.target, zoom: zoom)))
    }

    // MARK: - View
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button("강남으로") {
                    logger.info("Compose: Nested depth=\(self.depth) 강남으로 이동")
                    self.mapState.move(to: MapCamera(target: MapCoordinate(latitude: 37.4979, longitude: 127.0276), zoom: 15.0), animation: .none, duration: 0.0)
                }
                Button("한 단계 더") {
                    self.onPush()
                }
                Button("처음으로") {
                    self.onPopToRoot()
                }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            NaverMapView(state: self.mapState, ignoresSafeArea: false)
        }
        .navigationTitle("지도 \(self.depth)")
        .modifier(MapLifecycleLogger(name: "Nested depth=\(self.depth)", state: self.mapState))
    }
}
