#if SKIP
import SwiftUI
import android.content.Context
import android.os.Handler
import android.os.Looper
import java.util.ArrayList
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.naver.maps.geometry.LatLng
import com.naver.maps.map.CameraAnimation
import com.naver.maps.map.CameraPosition
import com.naver.maps.map.CameraUpdate
import com.naver.maps.map.MapView
import com.naver.maps.map.NaverMap
import com.naver.maps.map.NaverMapOptions
import com.naver.maps.map.overlay.CircleOverlay
import com.naver.maps.map.overlay.InfoWindow
import com.naver.maps.map.overlay.Marker
import com.naver.maps.map.overlay.Overlay
import com.naver.maps.map.overlay.OverlayImage
import com.naver.maps.map.overlay.PathOverlay
import com.naver.maps.map.overlay.PolygonOverlay
import com.naver.maps.map.overlay.PolylineOverlay
import com.naver.maps.map.util.MarkerIcons

/// Android 구현 (A안): transpiled Swift에서 `AndroidView`로 `MapView`를 직접 감싼다.
struct NaverMapPlatformView: View {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(dp). 콘텐츠 패딩과 로고 마진에 px로 변환해 적용한다.
    let contentInsets: EdgeInsets
    /// `MapView`를 만들 때 `NaverMapOptions`로 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    /// id가 바뀔 때만 한 번 적용한다(P3).
    let cameraCommand: MapCameraCommand?
    /// id 기준 diff로 반영한다(M5, P4).
    let markers: [MapMarker]
    /// M7 오버레이.
    let overlays: [MapOverlay]
    /// 정보창을 열 마커 id(M6).
    let selectedMarkerId: String?
    /// 지도 → Swift 카메라 이벤트(M4).
    let onCameraEvent: (MapCameraEvent) -> Void
    let onMarkerTap: (String) -> Void
    let onMapTap: (MapCoordinate) -> Void
    let onInfoWindowTap: (String) -> Void

    // MARK: - View
    var body: some View {
        ComposeView { context in
            NaverMapAndroidView(modifier: context.modifier, contentInsets: self.contentInsets, initialCamera: self.initialCamera, cameraCommand: self.cameraCommand, markers: self.markers, overlays: self.overlays, selectedMarkerId: self.selectedMarkerId, onCameraEvent: self.onCameraEvent, onMarkerTap: self.onMarkerTap, onMapTap: self.onMapTap, onInfoWindowTap: self.onInfoWindowTap)
        }
    }
}

/// 공통 `Resources/Module.xcassets`가 Android에서 놓이는 assets 경로(M6).
/// **우회책**: Skip이 리소스를 `assets/<Kotlin 패키지 경로>/Resources/`에 그대로 복사하는 규칙(빌드 생성물에서 확인)에 의존한다.
/// 모듈명이나 Skip 복사 규칙이 바뀌면 런타임에 `fromAsset`이 실패한다(컴파일 타임에 잡히지 않음 → 에러 로그 + 기본 아이콘).
/// 이미지셋 안의 파일은 `<name>@3x.png` 한 장으로 둔다.
private let skipAssetCatalogPath = "swift/uipo/cskip/Resources/Module.xcassets"

/// 정보창 텍스트 어댑터(M6). SDK 추상 클래스 `InfoWindow.DefaultTextAdapter`를 transpiled Swift에서 상속한다(A안).
final class NaverInfoTextAdapter: InfoWindow.DefaultTextAdapter {
    // MARK: - Properties
    var text = ""

    // MARK: - Init
    init(context: Context) {
        super.init(context)
    }

    // MARK: - Method
    override func getText(_ infoWindow: InfoWindow) -> CharSequence {
        return self.text
    }
}

/// MapView 하나에 대한 적용 상태(여백·카메라 명령).
final class NaverMapAndroidState {
    // MARK: - Properties
    /// SDK 기본 로고 마진(px, start/top/end/bottom). 첫 적용 전에 읽어 둔다.
    var defaultLogoMargin: [Int]? = nil
    var appliedPadding: [Int]? = nil
    var appliedCommandId: Int? = nil
    /// 카메라 리스너를 등록한 NaverMap. onDispose에서 해제한다(M4).
    var listenedMap: NaverMap? = nil
    var cameraChangeListener: NaverMap.OnCameraChangeListener? = nil
    var cameraIdleListener: NaverMap.OnCameraIdleListener? = nil
    /// 애니메이션 없는 developer 변경 뒤 SDK idle을 기다리는 중인지(리사이즈 idle 누락 우회, M4).
    var isIdleExpected = false
    /// change 이벤트 순번. 합성 예약 뒤 다른 change가 왔는지(애니메이션이 이어지는지) 판별한다.
    var changeSequence = 0
    /// idle 합성 예약용. dispose 때 대기 중인 콜백을 모두 취소한다.
    let handler = Handler(Looper.getMainLooper())
    /// P4: id → SDK 마커 / 마지막으로 적용한 값(M5).
    var sdkMarkers: [String: Marker] = [:]
    var appliedMarkers: [String: MapMarker] = [:]
    /// 마지막으로 getMapAsync에 맡긴 마커 목록. recomposition마다 콜백을 등록하지 않기 위해 비교한다.
    var requestedMarkers: [MapMarker]? = nil
    /// 마지막으로 getMapAsync에 맡긴 선택 id(M6).
    var requestedSelectedId: String? = nil
    /// M7: id → SDK 오버레이 / 마지막으로 적용한 값 / 마지막으로 맡긴 목록 / 마지막으로 로그한 잘못된 형상.
    var sdkOverlays: [String: Overlay] = [:]
    var appliedOverlays: [String: MapOverlay] = [:]
    var requestedOverlays: [MapOverlay]? = nil
    var loggedInvalidOverlays: [String] = []
    /// 공통 에셋 이미지 캐시(이름 → 이미지).
    var assetImages: [String: OverlayImage] = [:]
    /// 공통 에셋의 화면 크기(px, [폭, 높이]). iOS와 같은 pt 크기가 되도록 계산해 둔다.
    var assetSizes: [String: [Int]] = [:]
    /// 지도 하나에 정보창 하나(M6). 처음 열 때 만든다(Context 필요).
    var infoWindow: InfoWindow? = nil
    var infoAdapter: NaverInfoTextAdapter? = nil
    var openedInfoMarkerId: String? = nil
    var openedInfoText: String? = nil
    /// onDispose 이후 늦게 도착한 getMapAsync 콜백에서 리스너를 등록하지 않기 위한 표시.
    var isDisposed = false

    // MARK: - Init
    init(appliedCommandId: Int?) {
        self.appliedCommandId = appliedCommandId
    }
}

/// `MapView`에 Activity 생명주기를 전달하고, safe area 여백과 카메라 명령을 적용한다.
///
/// - 관찰자를 등록하면 현재 상태까지의 이벤트(ON_CREATE → ON_START → ON_RESUME)가 순서대로 재생된다.
/// - 화면을 떠날 때(또는 Activity 파괴 시)(onDispose)는 관찰자를 해제하고, 현재 상태에 맞춰 onPause/onStop 후 onDestroy를 호출한다.
/// - 카메라 리스너(M4)는 생명주기 관찰자를 붙인 직후 `getMapAsync`로 한 번 등록하고, onDispose에서 해제한다.
/// - onSaveInstanceState / onLowMemory 전달은 M11에서 다룬다.
@Composable
func NaverMapAndroidView(modifier: Modifier, contentInsets: EdgeInsets, initialCamera: MapCamera, cameraCommand: MapCameraCommand?, markers: [MapMarker], overlays: [MapOverlay], selectedMarkerId: String?, onCameraEvent: (MapCameraEvent) -> Void, onMarkerTap: (String) -> Void, onMapTap: (MapCoordinate) -> Void, onInfoWindowTap: (String) -> Void) {
    let context = LocalContext.current
    let lifecycle = LocalLifecycleOwner.current.lifecycle
    // lifecycle이 바뀌면 이전 MapView는 onDispose에서 파괴되므로 새로 만든다(파괴된 뷰 재사용 방지).
    // 초기 카메라는 NaverMapOptions로 생성 시 1회만(P2).
    let mapView = remember(lifecycle) {
        let target = LatLng(initialCamera.target.latitude, initialCamera.target.longitude)
        let options = NaverMapOptions().camera(CameraPosition(target, initialCamera.zoom))
        return MapView(context, options)
    }
    // 이미 있던 명령은 재생하지 않는다(지도를 다시 만들면 initialCamera부터 시작).
    let mapState = remember(mapView) { NaverMapAndroidState(appliedCommandId: cameraCommand?.id) }
    // 리스너는 한 번만 등록하므로, 재구성으로 바뀐 최신 콜백을 State로 읽는다(Compose 관용구).
    let currentOnCameraEvent = rememberUpdatedState(onCameraEvent)
    let currentOnMarkerTap = rememberUpdatedState(onMarkerTap)
    let currentOnMapTap = rememberUpdatedState(onMapTap)
    let currentOnInfoWindowTap = rememberUpdatedState(onInfoWindowTap)

    DisposableEffect(lifecycle, mapView) {
        let observer = LifecycleEventObserver { _, event in
            switch event {
            case Lifecycle.Event.ON_CREATE:
                mapView.onCreate(nil)
            case Lifecycle.Event.ON_START:
                mapView.onStart()
            case Lifecycle.Event.ON_RESUME:
                mapView.onResume()
            case Lifecycle.Event.ON_PAUSE:
                mapView.onPause()
            case Lifecycle.Event.ON_STOP:
                mapView.onStop()
            default:
                // ON_DESTROY는 onDispose에서 한 번만 처리한다.
                break
            }
        }
        lifecycle.addObserver(observer)
        // addObserver가 ON_CREATE까지 재생한 뒤라 getMapAsync를 불러도 된다.
        mapState.isDisposed = false
        mapView.getMapAsync { naverMap in
            // onDispose 뒤에 늦게 도착한 콜백이면 아무것도 등록하지 않는다(M5 리뷰).
            guard !mapState.isDisposed else {
                return
            }
            registerCameraListeners(on: naverMap, state: mapState) { event in
                currentOnCameraEvent.value(event)
            }
            // 지도 빈 곳 탭(M5). 마커 클릭 리스너가 true를 반환하면 여기로 오지 않는다(P5).
            naverMap.onMapClickListener = NaverMap.OnMapClickListener { _, latLng in
                logger.info("Marker(Android): 지도 탭 \(describeCamera(latitude: latLng.latitude, longitude: latLng.longitude, zoom: naverMap.cameraPosition.zoom))")
                currentOnMapTap.value(MapCoordinate(latitude: latLng.latitude, longitude: latLng.longitude))
            }
        }

        onDispose {
            mapState.isDisposed = true
            mapState.handler.removeCallbacksAndMessages(nil)
            mapState.listenedMap?.onMapClickListener = nil
            unregisterCameraListeners(state: mapState)
            mapState.infoWindow?.close()
            mapState.openedInfoMarkerId = nil
            mapState.openedInfoText = nil
            removeAllMarkers(state: mapState)
            removeAllOverlays(state: mapState)
            currentOnCameraEvent.value(MapCameraEvent.destroyed)
            lifecycle.removeObserver(observer)
            let state = lifecycle.currentState
            if state.isAtLeast(Lifecycle.State.RESUMED) {
                mapView.onPause()
            }
            if state.isAtLeast(Lifecycle.State.STARTED) {
                mapView.onStop()
            }
            mapView.onDestroy()
        }
    }

    AndroidView(factory: { _ in mapView }, modifier: modifier, update: { view in
        // SwiftUI 값은 dp, 네이버 SDK는 px. leading/trailing → left/right (LTR 전제).
        let density = Double(view.resources.displayMetrics.density)
        // 로고 가림 방지가 목적이므로 내림 대신 반올림한다.
        let padding = [
            Int((contentInsets.leading * density).rounded()),
            Int((contentInsets.top * density).rounded()),
            Int((contentInsets.trailing * density).rounded()),
            Int((contentInsets.bottom * density).rounded())
        ]
        // recomposition마다 getMapAsync 콜백을 등록하지 않도록, 바뀐 것이 있을 때만 등록한다.
        if mapState.appliedPadding != padding {
            view.getMapAsync { naverMap in
                applyInsets(padding: padding, to: naverMap, state: mapState)
            }
        }
        // 마커 diff → 정보창 순서로 적용한다(정보창은 SDK 마커가 있어야 열 수 있다).
        if mapState.requestedMarkers != markers || mapState.requestedSelectedId != selectedMarkerId {
            mapState.requestedMarkers = markers
            mapState.requestedSelectedId = selectedMarkerId
            let context = view.context
            view.getMapAsync { naverMap in
                applyMarkers(markers, to: naverMap, state: mapState, context: context) { id in
                    currentOnMarkerTap.value(id)
                }
                applyInfoWindow(selectedMarkerId: selectedMarkerId, state: mapState, context: context) { id in
                    currentOnInfoWindowTap.value(id)
                }
            }
        }
        if mapState.requestedOverlays != overlays {
            mapState.requestedOverlays = overlays
            view.getMapAsync { naverMap in
                applyOverlays(overlays, to: naverMap, state: mapState, density: density)
            }
        }
        if let command = cameraCommand, mapState.appliedCommandId != command.id {
            mapState.appliedCommandId = command.id
            view.getMapAsync { naverMap in
                applyCameraCommand(command, to: naverMap)
            }
        }
    })
}

/// P4: id 기준 diff. 바뀌지 않은 마커는 건드리지 않고, 바뀐 속성만 설정한다(M5).
private func applyMarkers(_ markers: [MapMarker], to naverMap: NaverMap, state: NaverMapAndroidState, context: Context, onMarkerTap: (String) -> Void) {
    guard !state.isDisposed else {
        return
    }
    let diff = MapMarkerDiff(applied: state.appliedMarkers, markers: markers)
    guard !diff.isEmpty else {
        return
    }
    for id in diff.removedIds {
        state.sdkMarkers[id]?.map = nil
        state.sdkMarkers[id] = nil
        state.appliedMarkers[id] = nil
    }
    for marker in diff.added {
        let sdkMarker = Marker()
        sdkMarker.position = LatLng(marker.coordinate.latitude, marker.coordinate.longitude)
        sdkMarker.captionText = marker.caption
        applyIcon(of: marker, to: sdkMarker, state: state, context: context)
        let id = marker.id
        // P5: true를 반환해 이벤트를 소비한다 → 지도 클릭 리스너로 넘어가지 않는다.
        sdkMarker.onClickListener = Overlay.OnClickListener { _ in
            logger.info("Marker(Android): 마커 탭 id=\(id)")
            onMarkerTap(id)
            return true
        }
        sdkMarker.map = naverMap
        state.sdkMarkers[id] = sdkMarker
        state.appliedMarkers[id] = marker
    }
    for update in diff.updated {
        guard let sdkMarker = state.sdkMarkers[update.new.id] else {
            logger.error("Marker(Android): 갱신 대상 SDK 마커 없음 id=\(update.new.id)")
            continue
        }
        if update.old.coordinate != update.new.coordinate {
            sdkMarker.position = LatLng(update.new.coordinate.latitude, update.new.coordinate.longitude)
        }
        if update.old.caption != update.new.caption {
            sdkMarker.captionText = update.new.caption
        }
        if update.old.icon != update.new.icon || update.old.tint != update.new.tint {
            applyIcon(of: update.new, to: sdkMarker, state: state, context: context)
        }
        state.appliedMarkers[update.new.id] = update.new
    }
    logger.info("Marker(Android): \(diff.logDescription(total: state.sdkMarkers.count))")
}

/// 아이콘·틴트 적용(M6). 틴트는 가산 혼합이라 `tinted`만 검정 아이콘 + 지정색, 나머지는 틴트를 지운다(0 = 투명).
private func applyIcon(of marker: MapMarker, to sdkMarker: Marker, state: NaverMapAndroidState, context: Context) {
    // 에셋에서 다른 아이콘으로 바뀔 때 직접 지정한 크기가 남지 않도록 먼저 되돌린다.
    sdkMarker.width = Marker.SIZE_AUTO
    sdkMarker.height = Marker.SIZE_AUTO
    switch marker.icon {
    case .sdkDefault:
        sdkMarker.icon = Marker.DEFAULT_ICON
        sdkMarker.iconTintColor = 0
    case .tinted:
        sdkMarker.icon = MarkerIcons.BLACK
        sdkMarker.iconTintColor = makeColor(marker)
    case .asset(let name):
        if state.assetImages[name] == nil {
            // Skip은 Resources/Module.xcassets를 assets/<패키지 경로>/Resources/ 아래에 그대로 복사한다(빌드 생성물에서 확인).
            // 이미지셋 안의 파일 이름은 `<name>@3x.png` 규칙으로 둔다.
            let path = "\(skipAssetCatalogPath)/\(name).imageset/\(name)@3x.png"
            let image = OverlayImage.fromAsset(path)
            state.assetImages[name] = image
            // 비트맵 디코딩은 메인 스레드에서 이름당 1회(캐시). 큰 이미지·많은 종류면 M12에서 재검토한다.
            // SDK는 fromAsset 비트맵을 원본 px 그대로 그린다(72px → 27.4dp, M6 측정). iOS는 @3x를 1/3 pt로 그리므로
            // "px ÷ 3 × 화면 density"로 마커 크기를 직접 지정해 양쪽 크기를 맞춘다.
            let density = Double(context.resources.displayMetrics.density)
            if let bitmap = image.getBitmap(context) {
                let width = Int((Double(bitmap.width) / 3.0 * density).rounded())
                let height = Int((Double(bitmap.height) / 3.0 * density).rounded())
                state.assetSizes[name] = [width, height]
                logger.info("Marker(Android): 에셋 \(name) 비트맵 \(bitmap.width)x\(bitmap.height)px → 마커 \(width)x\(height)px (\(Double(width) / density)x\(Double(height) / density)dp)")
            } else {
                logger.error("Marker(Android): 에셋 \(name) 비트맵을 읽지 못함 path=\(path)")
            }
        }
        sdkMarker.icon = state.assetImages[name] ?? Marker.DEFAULT_ICON
        sdkMarker.iconTintColor = 0
        if let size = state.assetSizes[name] {
            sdkMarker.width = size[0]
            sdkMarker.height = size[1]
        }
    }
}

/// 선택 id·텍스트가 바뀌었을 때만 정보창을 열고 닫거나 다시 그린다(M6). 선택된 마커가 없으면 닫는다.
private func applyInfoWindow(selectedMarkerId: String?, state: NaverMapAndroidState, context: Context, onInfoWindowTap: (String) -> Void) {
    guard !state.isDisposed else {
        return
    }
    var targetId: String? = nil
    if let id = selectedMarkerId, state.sdkMarkers[id] != nil {
        targetId = id
    }
    var text: String? = nil
    if let id = targetId {
        text = state.appliedMarkers[id]?.infoWindowText
    }
    guard targetId != state.openedInfoMarkerId || text != state.openedInfoText else {
        return
    }
    guard let id = targetId, let sdkMarker = state.sdkMarkers[id], let text else {
        state.infoWindow?.close()
        logger.info("InfoWindow(Android): 닫힘 (이전 id=\(state.openedInfoMarkerId ?? "-"))")
        state.openedInfoMarkerId = nil
        state.openedInfoText = nil
        return
    }
    let adapter = state.infoAdapter ?? NaverInfoTextAdapter(context: context)
    let infoWindow = state.infoWindow ?? InfoWindow(adapter)
    if state.infoWindow == nil {
        // 정보창 탭은 소비해 지도 탭으로 넘기지 않는다.
        infoWindow.onClickListener = Overlay.OnClickListener { _ in
            if let openedId = state.openedInfoMarkerId {
                logger.info("InfoWindow(Android): 탭 id=\(openedId)")
                onInfoWindowTap(openedId)
            }
            return true
        }
        state.infoAdapter = adapter
        state.infoWindow = infoWindow
    }
    adapter.text = text
    if state.openedInfoMarkerId == id {
        infoWindow.invalidate()
        logger.info("InfoWindow(Android): 텍스트 갱신 id=\(id) text=\(text)")
    } else {
        infoWindow.open(sdkMarker)
        logger.info("InfoWindow(Android): 열림 id=\(id) text=\(text)")
    }
    state.openedInfoMarkerId = id
    state.openedInfoText = text
}

/// M7: id 기준 diff. 종류가 바뀌면 다시 만들고, 형상·스타일은 바뀐 쪽만 다시 설정한다.
private func applyOverlays(_ overlays: [MapOverlay], to naverMap: NaverMap, state: NaverMapAndroidState, density: Double) {
    guard !state.isDisposed else {
        return
    }
    let diff = MapOverlayDiff(applied: state.appliedOverlays, overlays: overlays)
    if diff.invalid != state.loggedInvalidOverlays {
        state.loggedInvalidOverlays = diff.invalid
        for message in diff.invalid {
            logger.error("Overlay(Android): 잘못된 형상 건너뜀 \(message)")
        }
    }
    guard !diff.isEmpty else {
        return
    }
    for id in diff.removedIds {
        state.sdkOverlays[id]?.map = nil
        state.sdkOverlays[id] = nil
        state.appliedOverlays[id] = nil
    }
    for overlay in diff.added {
        let sdkOverlay = makeOverlay(overlay)
        applyOverlayStyle(of: overlay, to: sdkOverlay, density: density)
        sdkOverlay.map = naverMap
        state.sdkOverlays[overlay.id] = sdkOverlay
        state.appliedOverlays[overlay.id] = overlay
    }
    for update in diff.updated {
        guard let sdkOverlay = state.sdkOverlays[update.new.id] else {
            logger.error("Overlay(Android): 갱신 대상 SDK 오버레이 없음 id=\(update.new.id)")
            continue
        }
        if update.isGeometryChanged {
            applyOverlayGeometry(of: update.new, to: sdkOverlay)
        }
        if update.isStyleChanged {
            applyOverlayStyle(of: update.new, to: sdkOverlay, density: density)
        }
        state.appliedOverlays[update.new.id] = update.new
    }
    logger.info("Overlay(Android): \(diff.logDescription(total: state.sdkOverlays.count))")
}

/// SDK 좌표 목록. Skip `Array.kotlin()`은 `MutableList<*>`(타입 소거)라, 타입이 맞는 `ArrayList<LatLng>`를 직접 채운다(M7).
private func makeLatLngList(_ coordinates: [MapCoordinate]) -> ArrayList<LatLng> {
    let list = ArrayList<LatLng>()
    for coordinate in coordinates {
        list.add(LatLng(coordinate.latitude, coordinate.longitude))
    }
    return list
}

/// 형상 검증(`MapOverlay.validationError`)을 통과한 값만 들어온다. Android 생성자·setCoords는 좌표가 부족하면 예외를 던진다.
private func makeOverlay(_ overlay: MapOverlay) -> Overlay {
    switch overlay.kind {
    case .polyline:
        let polyline = PolylineOverlay()
        polyline.coords = makeLatLngList(overlay.coordinates)
        return polyline
    case .polygon:
        let polygon = PolygonOverlay()
        polygon.coords = makeLatLngList(overlay.coordinates)
        return polygon
    case .circle:
        let circle = CircleOverlay()
        circle.center = LatLng(overlay.coordinates[0].latitude, overlay.coordinates[0].longitude)
        circle.radius = overlay.radius
        return circle
    case .path:
        let path = PathOverlay()
        path.coords = makeLatLngList(overlay.coordinates)
        return path
    }
}

private func applyOverlayGeometry(of overlay: MapOverlay, to sdkOverlay: Overlay) {
    if let polyline = sdkOverlay as? PolylineOverlay {
        polyline.coords = makeLatLngList(overlay.coordinates)
    } else if let polygon = sdkOverlay as? PolygonOverlay {
        polygon.coords = makeLatLngList(overlay.coordinates)
    } else if let circle = sdkOverlay as? CircleOverlay {
        circle.center = LatLng(overlay.coordinates[0].latitude, overlay.coordinates[0].longitude)
        circle.radius = overlay.radius
    } else if let path = sdkOverlay as? PathOverlay {
        path.coords = makeLatLngList(overlay.coordinates)
    }
}

/// 두께·패턴은 dp → px(반올림). 점선은 가변 인자(`int...`)에 배열 대신 개별 인자로 넘긴다(M7 결정 4).
private func applyOverlayStyle(of overlay: MapOverlay, to sdkOverlay: Overlay, density: Double) {
    let width = Int((overlay.strokeWidth * density).rounded())
    let dash = Int((overlay.dash * density).rounded())
    let gap = Int((overlay.gap * density).rounded())
    let isDashed = overlay.dash > 0.0
    if let polyline = sdkOverlay as? PolylineOverlay {
        polyline.width = width
        polyline.color = makeArgb(overlay.strokeColor)
        if isDashed {
            polyline.setPattern(dash, gap)
        } else {
            polyline.setPattern()
        }
        polyline.capType = PolylineOverlay.LineCap.Round
        polyline.joinType = PolylineOverlay.LineJoin.Round
    } else if let polygon = sdkOverlay as? PolygonOverlay {
        polygon.color = makeArgb(overlay.fillColor)
        polygon.outlineWidth = width
        polygon.outlineColor = makeArgb(overlay.strokeColor)
        if isDashed {
            polygon.setOutlinePattern(dash, gap)
        } else {
            polygon.setOutlinePattern()
        }
    } else if let circle = sdkOverlay as? CircleOverlay {
        circle.color = makeArgb(overlay.fillColor)
        circle.outlineWidth = width
        circle.outlineColor = makeArgb(overlay.strokeColor)
    } else if let path = sdkOverlay as? PathOverlay {
        path.width = width
        path.outlineWidth = Int(density.rounded())
        path.color = makeArgb(overlay.strokeColor)
        path.outlineColor = android.graphics.Color.WHITE
        path.passedColor = makeArgb(overlay.passedColor)
        path.passedOutlineColor = android.graphics.Color.WHITE
        path.progress = overlay.progress
    }
}

private func makeArgb(_ color: MapColor) -> Int {
    android.graphics.Color.argb(color.alpha255, color.red, color.green, color.blue)
}

private func removeAllOverlays(state: NaverMapAndroidState) {
    for overlay in state.sdkOverlays.values {
        overlay.map = nil
    }
    state.sdkOverlays.removeAll()
    state.appliedOverlays.removeAll()
    state.requestedOverlays = nil
    state.loggedInvalidOverlays = []
}

private func removeAllMarkers(state: NaverMapAndroidState) {
    for marker in state.sdkMarkers.values {
        marker.map = nil
    }
    state.sdkMarkers.removeAll()
    state.appliedMarkers.removeAll()
    state.requestedMarkers = nil
    state.requestedSelectedId = nil
}

private func makeColor(_ marker: MapMarker) -> Int {
    android.graphics.Color.rgb(marker.red, marker.green, marker.blue)
}

/// 값이 바뀐 경우에만 콘텐츠 패딩과 로고 마진(기본값 + 패딩)을 적용한다.
private func applyInsets(padding: [Int], to naverMap: NaverMap, state: NaverMapAndroidState) {
    guard state.appliedPadding != padding else {
        return
    }
    let uiSettings = naverMap.uiSettings
    if state.defaultLogoMargin == nil {
        let margin = uiSettings.logoMargin
        state.defaultLogoMargin = [margin[0], margin[1], margin[2], margin[3]]
        logger.debug("NaverMapView(Android): 기본 logoMargin(px)=\(margin[0]),\(margin[1]),\(margin[2]),\(margin[3])")
    }
    let base = state.defaultLogoMargin ?? [0, 0, 0, 0]
    state.appliedPadding = padding
    // setContentPadding(left, top, right, bottom, keepCameraTarget), setLogoMargin(start, top, end, bottom) — 단위 px (API 레퍼런스)
    // keepCameraTarget = true: 카메라 좌표를 유지하고 콘텐츠 영역만 바꾼다(M3 결정 2).
    naverMap.setContentPadding(padding[0], padding[1], padding[2], padding[3], true)
    uiSettings.setLogoMargin(base[0] + padding[0], base[1] + padding[1], base[2] + padding[2], base[3] + padding[3])
    let camera = naverMap.cameraPosition
    logger.debug("NaverMapView(Android): padding(px) 적용 L\(padding[0]) T\(padding[1]) R\(padding[2]) B\(padding[3]) 카메라 \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
}

/// 카메라 변경·idle 리스너를 등록하고 준비 이벤트를 올린다(M4). 이미 등록했거나 dispose된 뒤면 아무것도 하지 않는다.
private func registerCameraListeners(on naverMap: NaverMap, state: NaverMapAndroidState, onCameraEvent: (MapCameraEvent) -> Void) {
    guard !state.isDisposed, state.listenedMap == nil else {
        return
    }
    let changeListener = NaverMap.OnCameraChangeListener { reason, animated in
        state.changeSequence += 1
        onCameraEvent(MapCameraEvent.changing(makeCamera(from: naverMap.cameraPosition), reason: MapCameraChangeReason(sdkValue: reason), animated: animated))
        // 우회(M4): 회전 등 MapView 리사이즈로 카메라가 바뀌면 onCameraChange(developer, false)만 오고 onCameraIdle이 오지 않는다.
        // (레퍼런스의 idle 발생 조건에 리사이즈가 없다.) 100ms 동안 idle도, 다른 change도 없으면 idle을 합성한다.
        // 애니메이션 도중 새 명령을 보내면 취소 시점에도 change(developer, false)가 오므로, 뒤이은 change가 있으면 합성하지 않는다.
        if !animated && reason == CameraUpdate.REASON_DEVELOPER {
            state.isIdleExpected = true
            let sequence = state.changeSequence
            state.handler.postDelayed({
                guard state.isIdleExpected, state.changeSequence == sequence, !state.isDisposed else {
                    return
                }
                state.isIdleExpected = false
                logger.debug("NaverMapView(Android): onCameraIdle 누락 → idle 합성")
                onCameraEvent(makeIdleEvent(from: naverMap))
            }, Int64(100))
        }
    }
    let idleListener = NaverMap.OnCameraIdleListener {
        state.isIdleExpected = false
        onCameraEvent(makeIdleEvent(from: naverMap))
    }
    naverMap.addOnCameraChangeListener(changeListener)
    naverMap.addOnCameraIdleListener(idleListener)
    state.listenedMap = naverMap
    state.cameraChangeListener = changeListener
    state.cameraIdleListener = idleListener
    onCameraEvent(MapCameraEvent.ready(makeCamera(from: naverMap.cameraPosition)))
}

private func unregisterCameraListeners(state: NaverMapAndroidState) {
    guard let naverMap = state.listenedMap else {
        return
    }
    if let changeListener = state.cameraChangeListener {
        naverMap.removeOnCameraChangeListener(changeListener)
    }
    if let idleListener = state.cameraIdleListener {
        naverMap.removeOnCameraIdleListener(idleListener)
    }
    state.listenedMap = nil
    state.cameraChangeListener = nil
    state.cameraIdleListener = nil
}

private func makeIdleEvent(from naverMap: NaverMap) -> MapCameraEvent {
    let bounds = naverMap.contentBounds
    let mapBounds = MapBounds(
        southWest: MapCoordinate(latitude: bounds.southWest.latitude, longitude: bounds.southWest.longitude),
        northEast: MapCoordinate(latitude: bounds.northEast.latitude, longitude: bounds.northEast.longitude)
    )
    return MapCameraEvent.idle(makeCamera(from: naverMap.cameraPosition), bounds: mapBounds)
}

private func makeCamera(from position: CameraPosition) -> MapCamera {
    MapCamera(target: MapCoordinate(latitude: position.target.latitude, longitude: position.target.longitude), zoom: position.zoom)
}

private func applyCameraCommand(_ command: MapCameraCommand, to naverMap: NaverMap) {
    let update: CameraUpdate
    switch command.move {
    case .moveTo(let camera):
        update = CameraUpdate.scrollAndZoomTo(LatLng(camera.target.latitude, camera.target.longitude), camera.zoom)
    case .zoomBy(let delta):
        update = CameraUpdate.zoomBy(delta)
    }
    let commandId = command.id
    // duration은 ms(long). Swift Int64 → Kotlin Long (CLAUDE.md 6절 숫자 규칙).
    update.animate(sdkAnimation(command.animation), Int64(command.duration * 1000.0))
        .finishCallback(CameraUpdate.FinishCallback {
            let camera = naverMap.cameraPosition
            logger.info("Camera(Android): 완료 id=\(commandId) \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
        })
        .cancelCallback(CameraUpdate.CancelCallback {
            let camera = naverMap.cameraPosition
            logger.info("Camera(Android): 취소 id=\(commandId) \(describeCamera(latitude: camera.target.latitude, longitude: camera.target.longitude, zoom: camera.zoom))")
        })
    naverMap.moveCamera(update)
}

private func sdkAnimation(_ animation: MapCameraAnimation) -> CameraAnimation {
    switch animation {
    case .none:
        return CameraAnimation.None
    case .linear:
        return CameraAnimation.Linear
    case .easing:
        return CameraAnimation.Easing
    case .fly:
        return CameraAnimation.Fly
    }
}
#endif
