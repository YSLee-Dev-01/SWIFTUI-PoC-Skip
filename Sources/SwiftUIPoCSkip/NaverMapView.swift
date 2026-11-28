import SwiftUI

/// 지도 뷰의 레이아웃 정보 (디버그·검증용).
struct MapLayoutInfo: Equatable {
    /// safe area 안쪽 영역의 크기. `ignoresSafeArea`면 지도는 여기에 `insets`만큼 더 확장되어 그려진다.
    var size: CGSize
    /// 지도가 safe area로 확장된 양. 로고 마진과 콘텐츠 패딩에 그대로 쓰인다.
    var insets: EdgeInsets
}

/// 네이버 지도 공통 진입점.
///
/// - 기본은 전체 화면이다. 지도가 맞닿은 safe area(상태바·탭바·홈 인디케이터)까지 확장되고,
///   확장된 만큼 로고 마진과 콘텐츠 패딩을 넣어 로고가 시스템 UI에 가려지지 않게 한다(공식 가이드의 로고 가림 금지 규정).
/// - **화면 가장자리에 닿지 않는 레이아웃**(고정 높이, 위아래에 다른 뷰가 있는 배치)에서는 `ignoresSafeArea: false`를 넘긴다.
///   Skip(Android)은 가장자리에 닿지 않은 뷰도 `.ignoresSafeArea()`로 확장해 옆 뷰를 덮는다(M2 걸림돌).
/// - 플랫폼 구현은 `NaverMapPlatformView`(`NaverMapView+iOS.swift` / `NaverMapView+Android.swift`)이다.
struct NaverMapView: View {
    // MARK: - Properties
    /// 카메라 명령·초기 카메라·현재 카메라를 담는 공통 상태. 없으면 기본 카메라(서울시청)로만 표시한다.
    var state: NaverMapState? = nil
    /// 지도에 표시할 마커. 호출 측 상태를 값으로 넘기면 플랫폼이 id 기준 diff로 반영한다(M5).
    var markers: [MapMarker] = []
    /// 값이 있으면 마커를 SDK 클러스터러로 묶어 표시한다(M12). nil이면 개별 마커. 바꾸면 반대쪽 마커를 모두 지우고 다시 올린다.
    /// 클러스터링 모드에서는 `selectedMarkerId`(정보창)를 지원하지 않는다. leaf 마커는 SDK가 풀로 관리해서 정보창을 붙일 대상이 없다.
    var clustering: MapClustering? = nil
    /// 폴리라인·폴리곤·원·경로선(M7). 마커와 같은 id 기준 diff로 반영한다.
    var overlays: [MapOverlay] = []
    /// 지도 유형·레이어·야간 모드·UI 컨트롤(M9). 바뀐 항목만 플랫폼이 다시 설정한다.
    var appearance = MapAppearance()
    /// `true`(기본)면 safe area까지 화면 끝을 채운다. `false`면 safe area 안쪽에만 그린다.
    var ignoresSafeArea = true
    /// 마커 탭(마커 id). 마커 탭은 지도 탭으로 넘어가지 않는다(P5).
    var onMarkerTap: ((String) -> Void)? = nil
    /// 지도 빈 곳 탭(좌표).
    var onMapTap: ((MapCoordinate) -> Void)? = nil
    /// 정보창을 열 마커 id. nil이면 닫는다(M6). 해당 마커가 목록에 없으면 닫는다.
    var selectedMarkerId: String? = nil
    /// 정보창 탭(마커 id). 지도 탭으로 넘어가지 않는다.
    var onInfoWindowTap: ((String) -> Void)? = nil
    var onLayoutChange: ((MapLayoutInfo) -> Void)? = nil
    /// `nightMode = .system`일 때 야간 모드를 정한다(M9).
    @Environment(\.colorScheme) private var colorScheme

    // MARK: - View
    /// safe area를 존중하는 바깥 `GeometryReader`에서 inset을 읽고, 지도만 `.ignoresSafeArea()`로 확장한다.
    /// (`GeometryReader` 자체에 `.ignoresSafeArea()`를 걸면 iOS는 inset이 0으로 읽힌다 — M2에서 확인)
    var body: some View {
        GeometryReader { proxy in
            let insets = self.ignoresSafeArea ? Self.adjacentInsets(proxy.safeAreaInsets, safeFrame: proxy.frame(in: .global)) : EdgeInsets()
            let info = MapLayoutInfo(size: proxy.size, insets: insets)
            self.platformMap(insets: insets, edges: Self.expandedEdges(insets: insets))
                .onAppear {
                    self.onLayoutChange?(info)
                }
                .onChange(of: info) { _, newValue in
                    self.onLayoutChange?(newValue)
                }
        }
    }
}

// MARK: - View
private extension NaverMapView {
    @ViewBuilder
    func platformMap(insets: EdgeInsets, edges: Edge.Set) -> some View {
        // state의 프로퍼티를 body에서 읽어야 관찰이 등록되고, 명령이 바뀔 때 플랫폼 뷰가 갱신된다.
        // 지도를 새로 만들 때 쓸 카메라: 이전 지도가 있었으면 마지막 idle 카메라로 복원한다(M10). 관찰하지 않는 값이다.
        let initialCamera = self.state?.creationCamera ?? MapCamera.seoulCityHall
        let cameraCommand = self.state?.cameraCommand
        let locationCommand = self.state?.locationCommand
        // 지도 → Swift(M4). 카메라 값(camera/liveCamera)은 여기서 읽지 않는다 — 읽으면 지도가 움직일 때마다 이 body가 다시 평가된다.
        let state = self.state
        let onCameraEvent: (MapCameraEvent) -> Void = { event in
            state?.handle(event)
        }
        let onLocationEvent: (MapLocationEvent) -> Void = { event in
            state?.handleLocation(event)
        }
        let onMarkerTap = self.onMarkerTap ?? { _ in }
        let onMapTap = self.onMapTap ?? { _ in }
        let onInfoWindowTap = self.onInfoWindowTap ?? { _ in }
        let appearance = ResolvedMapAppearance(self.appearance, isDarkScheme: self.colorScheme == .dark)
        if self.ignoresSafeArea {
            NaverMapPlatformView(contentInsets: insets, initialCamera: initialCamera, cameraCommand: cameraCommand, locationCommand: locationCommand, markers: self.markers, clustering: self.clustering, overlays: self.overlays, appearance: appearance, selectedMarkerId: self.selectedMarkerId, onCameraEvent: onCameraEvent, onLocationEvent: onLocationEvent, onMarkerTap: onMarkerTap, onMapTap: onMapTap, onInfoWindowTap: onInfoWindowTap)
                // 맞닿은 가장자리로만 확장한다(M10). Skip은 닿지 않은 위쪽까지 확장해 위 형제 뷰를 덮었다(M7 관찰).
                .ignoresSafeArea(.all, edges: edges)
        } else {
            NaverMapPlatformView(contentInsets: insets, initialCamera: initialCamera, cameraCommand: cameraCommand, locationCommand: locationCommand, markers: self.markers, clustering: self.clustering, overlays: self.overlays, appearance: appearance, selectedMarkerId: self.selectedMarkerId, onCameraEvent: onCameraEvent, onLocationEvent: onLocationEvent, onMarkerTap: onMarkerTap, onMapTap: onMapTap, onInfoWindowTap: onInfoWindowTap)
        }
    }
}

// MARK: - Method
private extension NaverMapView {
    /// 지도가 확장할 가장자리. 위·왼쪽은 실제로 맞닿았을 때만(inset이 0이 아님) 확장한다.
    /// 아래·오른쪽은 판별할 수 없어 항상 포함한다(iOS는 닿지 않으면 무시되고, Skip은 M2 규칙대로 `ignoresSafeArea: false`로 피한다).
    static func expandedEdges(insets: EdgeInsets) -> Edge.Set {
        var edges: Edge.Set = [.bottom, .trailing]
        if insets.top > 0.0 {
            edges.insert(.top)
        }
        if insets.leading > 0.0 {
            edges.insert(.leading)
        }
        return edges
    }

    /// 화면 가장자리에 실제로 닿은 쪽의 inset만 남긴다.
    ///
    /// iOS의 `safeAreaInsets`는 이미 맞닿은 가장자리만 보고하지만, Skip(Android)은 창 전체 기준 값(예: 상태바 24dp)을
    /// 가장자리에 닿지 않은 뷰에도 돌려준다. 그래서 safe 영역의 전역 위치가 inset 경계와 같을 때만 위·왼쪽 값을 쓴다.
    /// 아래·오른쪽은 창 크기를 알 수 없어 보정하지 않는다 → 가장자리에 닿지 않는 레이아웃은 `ignoresSafeArea: false`로 쓴다.
    static func adjacentInsets(_ insets: EdgeInsets, safeFrame: CGRect) -> EdgeInsets {
        let tolerance = 1.0
        let touchesTop = abs(safeFrame.minY - insets.top) <= tolerance
        let touchesLeading = abs(safeFrame.minX - insets.leading) <= tolerance
        return EdgeInsets(
            top: touchesTop ? insets.top : 0.0,
            leading: touchesLeading ? insets.leading : 0.0,
            bottom: insets.bottom,
            trailing: insets.trailing
        )
    }
}
