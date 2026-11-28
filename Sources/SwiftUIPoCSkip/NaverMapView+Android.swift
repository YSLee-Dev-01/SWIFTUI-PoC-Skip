#if SKIP
import SwiftUI
import android.Manifest
import android.app.Activity
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import java.lang.ref.WeakReference
import java.util.ArrayList
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.naver.maps.geometry.LatLng
import com.naver.maps.map.CameraAnimation
import com.naver.maps.map.CameraPosition
import com.naver.maps.map.CameraUpdate
import com.naver.maps.map.LocationTrackingMode
import com.naver.maps.map.MapView
import com.naver.maps.map.NaverMap
import com.naver.maps.map.NaverMapOptions
import com.naver.maps.map.clustering.Clusterer
import com.naver.maps.map.clustering.ClusteringKey
import com.naver.maps.map.clustering.DefaultLeafMarkerUpdater
import com.naver.maps.map.clustering.LeafMarkerInfo
import com.naver.maps.map.overlay.CircleOverlay
import com.naver.maps.map.overlay.InfoWindow
import com.naver.maps.map.overlay.Marker
import com.naver.maps.map.overlay.Overlay
import com.naver.maps.map.overlay.OverlayImage
import com.naver.maps.map.overlay.PathOverlay
import com.naver.maps.map.overlay.PolygonOverlay
import com.naver.maps.map.overlay.PolylineOverlay
import com.naver.maps.map.util.FusedLocationSource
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
    /// 현위치 모드 명령(M8). id가 바뀔 때만 한 번 적용한다.
    let locationCommand: MapLocationCommand?
    /// id 기준 diff로 반영한다(M5, P4).
    let markers: [MapMarker]
    /// 값이 있으면 `markers`를 SDK 클러스터러로 표시한다(M12).
    let clustering: MapClustering?
    /// M7 오버레이.
    let overlays: [MapOverlay]
    /// 지도 유형·레이어·야간 모드·컨트롤(M9).
    let appearance: ResolvedMapAppearance
    /// 정보창을 열 마커 id(M6).
    let selectedMarkerId: String?
    /// 지도 → Swift 카메라 이벤트(M4).
    let onCameraEvent: (MapCameraEvent) -> Void
    /// 지도 → Swift 현위치 이벤트(M8).
    let onLocationEvent: (MapLocationEvent) -> Void
    let onMarkerTap: (String) -> Void
    let onMapTap: (MapCoordinate) -> Void
    let onInfoWindowTap: (String) -> Void

    // MARK: - View
    var body: some View {
        ComposeView { context in
            NaverMapAndroidView(modifier: context.modifier, contentInsets: self.contentInsets, initialCamera: self.initialCamera, cameraCommand: self.cameraCommand, locationCommand: self.locationCommand, markers: self.markers, clustering: self.clustering, overlays: self.overlays, appearance: self.appearance, selectedMarkerId: self.selectedMarkerId, onCameraEvent: self.onCameraEvent, onLocationEvent: self.onLocationEvent, onMarkerTap: self.onMarkerTap, onMapTap: self.onMapTap, onInfoWindowTap: self.onInfoWindowTap)
        }
    }
}

/// 공통 `Resources/Module.xcassets`가 Android에서 놓이는 assets 경로(M6).
/// **우회책**: Skip이 리소스를 `assets/<Kotlin 패키지 경로>/Resources/`에 그대로 복사하는 규칙(빌드 생성물에서 확인)에 의존한다.
/// 모듈명이나 Skip 복사 규칙이 바뀌면 런타임에 `fromAsset`이 실패한다(컴파일 타임에 잡히지 않음 → 에러 로그 + 기본 아이콘).
/// 이미지셋 안의 파일은 `<name>@3x.png` 한 장으로 둔다.
private let skipAssetCatalogPath = "swift/uipo/cskip/Resources/Module.xcassets"

/// 터치가 시작되면 부모에게 가로채기 금지를 요청하는 `MapView`(M10).
///
/// `MapView`가 드래그를 처리해도 Compose 쪽에서는 소비되지 않은 이벤트로 남아, 부모 `ScrollView`·sheet가
/// 같은 드래그로 함께 스크롤되거나 닫혔다(실측). Compose `AndroidView`는 안쪽 View의
/// `requestDisallowInterceptTouchEvent(true)`를 받으면 그 제스처 동안 부모 Compose에 이벤트를 넘기지 않는다.
/// (Compose modifier로 이벤트를 소비하면 AndroidView가 View에 취소를 보내 지도 제스처까지 멈췄다 — 실측)
final class TouchClaimingMapView: MapView {
    // MARK: - Init
    init(context: Context, options: NaverMapOptions) {
        super.init(context, options)
    }

    // MARK: - Method
    override func dispatchTouchEvent(_ event: MotionEvent) -> Bool {
        // 부모 ViewGroup은 다음 ACTION_DOWN에서 이 플래그를 초기화하므로, 제스처 시작마다 다시 요청한다.
        if event.actionMasked == MotionEvent.ACTION_DOWN {
            self.parent?.requestDisallowInterceptTouchEvent(true)
        }
        return super.dispatchTouchEvent(event)
    }
}

/// M11: 시스템 메모리 경고를 `MapView.onLowMemory()`로 전달한다. Compose에는 Activity의 onLowMemory를 받는 경로가 없어 Context 콜백으로 받는다.
/// `onTrimMemory`는 `RUNNING_CRITICAL` 이상만 전달한다. `UI_HIDDEN`(화면이 가려질 때마다 옴)에서 캐시를 비우면 복귀할 때 타일을 다시 받아야 한다.
/// `BACKGROUND`(40) 이상은 백그라운드 앱이 종료 후보가 됐다는 신호라 의도적으로 전달한다. 저수준에서 `onLowMemory`와 함께 오면 두 번 호출될 수 있지만 캐시 정리라 무해하다.
final class MapMemoryCallbacks: ComponentCallbacks2 {
    // MARK: - Properties
    let mapView: MapView

    // MARK: - Init
    init(mapView: MapView) {
        self.mapView = mapView
    }

    // MARK: - Method
    override func onTrimMemory(_ level: Int) {
        guard level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL && level != ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN else {
            logger.info("Lifecycle(Android): onTrimMemory level=\(level) → 전달 안 함")
            return
        }
        logger.info("Lifecycle(Android): onTrimMemory level=\(level) → MapView.onLowMemory")
        self.mapView.onLowMemory()
    }

    override func onLowMemory() {
        logger.info("Lifecycle(Android): onLowMemory → MapView.onLowMemory")
        self.mapView.onLowMemory()
    }

    override func onConfigurationChanged(_ newConfig: Configuration) {
    }
}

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

/// M11: 해제한 MapView가 GC 뒤 실제로 사라지는지 확인한다. Compose가 슬롯을 비울 시간을 준 뒤 GC를 요청하고,
/// 아직 남아 있으면 간격을 늘려 다시 확인한다(첫 확인에서 남는 경우가 있어 늦은 해제와 누수를 구분한다).
/// `intervals`는 확인 사이 간격(ms)이다. [1000, 4000, 10000]이면 누적 약 1.5초·6초·16.5초(GC 대기 500ms 포함)에 확인한다.
/// `Runtime.gc()`는 힌트일 뿐이므로 "사라짐"만 확정이고, "남아 있음"은 heap 덤프로 확인해야 한다.
func reportDeallocation(of mapView: MapView) {
    let reference = WeakReference<MapView>(mapView)
    checkDeallocation(reference: reference, handler: Handler(Looper.getMainLooper()), intervals: [1000, 4000, 10000], elapsed: 0)
}

private func checkDeallocation(reference: WeakReference<MapView>, handler: Handler, intervals: [Int], elapsed: Int) {
    guard let delay = intervals.first else {
        return
    }
    handler.postDelayed({
        java.lang.Runtime.getRuntime().gc()
        handler.postDelayed({
            let total = elapsed + delay + 500
            let isDeallocated = reference.get() == nil
            let remaining = Array(intervals.dropFirst())
            // 아직 남아 있고 재확인 기회가 있으면 결과를 미룬다.
            if !isDeallocated && !remaining.isEmpty {
                logger.info("Lifecycle(Android): 해제 확인 \(total)ms 아직 남아 있음 → 재확인")
                checkDeallocation(reference: reference, handler: handler, intervals: remaining, elapsed: total)
                return
            }
            MapInstanceTracker.reportDeallocation(platform: "Android", isDeallocated: isDeallocated, detail: "MapView=\(isDeallocated ? "nil" : "있음") \(total)ms")
        }, Int64(500))
    }, Int64(delay))
}

/// 클러스터러 키(M12). 같은 id면 같은 데이터로 본다(`Hashable` → Kotlin `equals`/`hashCode`, id 기준).
final class MapClusterKey: ClusteringKey, Hashable {
    // MARK: - Properties
    let marker: MapMarker
    let latLng: LatLng

    // MARK: - Init
    init(marker: MapMarker) {
        self.marker = marker
        self.latLng = LatLng(marker.coordinate.latitude, marker.coordinate.longitude)
    }

    // MARK: - Method
    override func getPosition() -> LatLng {
        self.latLng
    }

    static func == (lhs: MapClusterKey, rhs: MapClusterKey) -> Bool {
        lhs.marker.id == rhs.marker.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(self.marker.id)
    }
}

/// leaf(낱개) 마커 업데이터(M12, P14 대응). SDK 기본 처리 뒤 공통 마커의 캡션·아이콘·탭을 붙인다.
final class MapLeafMarkerUpdater: DefaultLeafMarkerUpdater {
    // MARK: - Properties
    let state: NaverMapAndroidState
    let context: Context
    let onMarkerTap: (String) -> Void

    // MARK: - Init
    init(state: NaverMapAndroidState, context: Context, onMarkerTap: (String) -> Void) {
        self.state = state
        self.context = context
        self.onMarkerTap = onMarkerTap
        super.init()
    }

    // MARK: - Method
    override func updateLeafMarker(_ info: LeafMarkerInfo, _ marker: Marker) {
        super.updateLeafMarker(info, marker)
        guard let key = info.key as? MapClusterKey else {
            return
        }
        let id = key.marker.id
        marker.captionText = key.marker.caption
        applyIcon(of: key.marker, to: marker, state: self.state, context: self.context)
        let onMarkerTap = self.onMarkerTap
        marker.onClickListener = Overlay.OnClickListener { _ in
            logger.info("Marker(Android): 클러스터 leaf 탭 id=\(id)")
            onMarkerTap(id)
            return true
        }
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
    /// M12: 클러스터링 모드의 클러스터러와 id → 키. `appliedMarkers`는 두 모드가 함께 쓴다.
    var clusterer: Clusterer<MapClusterKey>? = nil
    var clusterKeys: [String: MapClusterKey] = [:]
    var appliedClustering: MapClustering? = nil
    var requestedClustering: MapClustering? = nil
    /// 마지막으로 getMapAsync에 맡긴 선택 id(M6).
    var requestedSelectedId: String? = nil
    /// M7: id → SDK 오버레이 / 마지막으로 적용한 값 / 마지막으로 맡긴 목록 / 마지막으로 로그한 잘못된 형상.
    var sdkOverlays: [String: Overlay] = [:]
    var appliedOverlays: [String: MapOverlay] = [:]
    var requestedOverlays: [MapOverlay]? = nil
    var loggedInvalidOverlays: [String] = []
    /// M9: 마지막으로 getMapAsync에 맡긴 모양 / 마지막으로 SDK에 적용한 모양.
    var requestedAppearance: ResolvedMapAppearance? = nil
    var appliedAppearance: ResolvedMapAppearance? = nil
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
    /// M8: 현위치. 위치 소스·리스너는 지도 준비 시 1회 등록하고 onDispose에서 해제한다.
    var appliedLocationCommandId: Int? = nil
    /// 위치 리스너를 등록한 NaverMap. 카메라 리스너(`listenedMap`)와 독립적으로 해제한다(M8 리뷰).
    var locationMap: NaverMap? = nil
    var locationSource: FusedLocationSource? = nil
    var optionChangeListener: NaverMap.OnOptionChangeListener? = nil
    var locationChangeListener: NaverMap.OnLocationChangeListener? = nil
    /// 권한 응답을 기다리는 동안 보류한 모드. 허용되면 적용하고, 거부되면 버린다.
    var pendingTrackingMode: MapLocationTrackingMode? = nil
    /// 권한 요청이 진행 중인지. 진행 중에 다시 launch하면 앞 요청이 빈 결과로 끝난다(M8 실측) → 다시 요청하지 않는다.
    var isRequestingPermission = false
    /// 이 지도에서 권한 요청이 거부됐는지. Android는 다시 요청하면 창을 또 띄우지만, iOS처럼 다시 묻지 않는다(공통 규칙, M8).
    var isPermissionDenied = false
    /// M9: SDK 현위치 버튼 등 SDK가 직접 위치 소스를 켜려다 권한이 없어 보류한 활성화 콜백(`ActivationHook`).
    var pendingActivation: Runnable? = nil
    var reportedTrackingMode = MapLocationTrackingMode.none

    // MARK: - Init
    init(appliedCommandId: Int?, appliedLocationCommandId: Int?) {
        self.appliedCommandId = appliedCommandId
        self.appliedLocationCommandId = appliedLocationCommandId
    }
}

/// `MapView`에 Activity 생명주기를 전달하고, safe area 여백과 카메라 명령을 적용한다.
///
/// - 관찰자를 등록하면 현재 상태까지의 이벤트(ON_CREATE → ON_START → ON_RESUME)가 순서대로 재생된다.
/// - 화면을 떠날 때(또는 Activity 파괴 시)(onDispose)는 관찰자를 해제하고, 현재 상태에 맞춰 onPause/onStop 후 onDestroy를 호출한다.
/// - 카메라 리스너(M4)는 생명주기 관찰자를 붙인 직후 `getMapAsync`로 한 번 등록하고, onDispose에서 해제한다.
/// - onLowMemory는 `MapMemoryCallbacks`로 전달한다(M11). onSaveInstanceState는 전달하지 않는다:
///   `onCreate(nil)`로 만들고 저장한 Bundle을 돌려줄 경로가 Compose에 없으므로, 카메라는 공통 `creationCamera`로 복원한다.
@Composable
func NaverMapAndroidView(modifier: Modifier, contentInsets: EdgeInsets, initialCamera: MapCamera, cameraCommand: MapCameraCommand?, locationCommand: MapLocationCommand?, markers: [MapMarker], clustering: MapClustering?, overlays: [MapOverlay], appearance: ResolvedMapAppearance, selectedMarkerId: String?, onCameraEvent: (MapCameraEvent) -> Void, onLocationEvent: (MapLocationEvent) -> Void, onMarkerTap: (String) -> Void, onMapTap: (MapCoordinate) -> Void, onInfoWindowTap: (String) -> Void) {
    let context = LocalContext.current
    let lifecycle = LocalLifecycleOwner.current.lifecycle
    // lifecycle이 바뀌면 이전 MapView는 onDispose에서 파괴되므로 새로 만든다(파괴된 뷰 재사용 방지).
    // 초기 카메라는 NaverMapOptions로 생성 시 1회만(P2).
    let mapView = remember(lifecycle) {
        let target = LatLng(initialCamera.target.latitude, initialCamera.target.longitude)
        let options = NaverMapOptions().camera(CameraPosition(target, initialCamera.zoom))
        return TouchClaimingMapView(context: context, options: options)
    }
    // 이미 있던 명령은 재생하지 않는다(지도를 다시 만들면 initialCamera부터 시작).
    let mapState = remember(mapView) { NaverMapAndroidState(appliedCommandId: cameraCommand?.id, appliedLocationCommandId: locationCommand?.id) }
    // 리스너는 한 번만 등록하므로, 재구성으로 바뀐 최신 콜백을 State로 읽는다(Compose 관용구).
    let currentOnCameraEvent = rememberUpdatedState(onCameraEvent)
    let currentOnMarkerTap = rememberUpdatedState(onMarkerTap)
    let currentOnMapTap = rememberUpdatedState(onMapTap)
    let currentOnInfoWindowTap = rememberUpdatedState(onInfoWindowTap)
    let currentOnLocationEvent = rememberUpdatedState(onLocationEvent)
    // M8: 권한은 SDK(FusedLocationSource 기본 ActivationHook)에 맡기지 않고 직접 요청한다.
    // SDK 경로는 Activity.onRequestPermissionsResult를 FusedLocationSource로 넘겨야 하는데, Skip 앱 셸은 로그만 남긴다.
    let permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result in
        mapState.isRequestingPermission = false
        // 요청이 중단되면(겹친 요청 등) 빈 결과가 온다. 거부가 아니므로 권한 상태를 바꾸지 않는다.
        guard !result.isEmpty() else {
            logger.info("Location(Android): 권한 요청 취소(빈 결과)")
            return
        }
        let isGranted = result[Manifest.permission.ACCESS_FINE_LOCATION] == true || result[Manifest.permission.ACCESS_COARSE_LOCATION] == true
        handlePermissionResult(isGranted: isGranted, mapView: mapView, state: mapState) { event in
            currentOnLocationEvent.value(event)
        }
    }
    let requestPermissionAction: () -> Void = {
        // Skip은 `arrayOf`를 skip.lib.Array 버전으로 바꾼다 → Java String[]은 `kotlin.arrayOf`로 만든다(M8).
        permissionLauncher.launch(kotlin.arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
    }
    // 활성화 훅(M9)은 SDK 객체에 오래 남으므로 첫 composition의 클로저 대신 최신 값을 읽는다(M9 리뷰).
    let currentRequestPermission = rememberUpdatedState(requestPermissionAction)
    let requestPermission: () -> Void = {
        currentRequestPermission.value()
    }

    DisposableEffect(lifecycle, mapView) {
        let observer = LifecycleEventObserver { _, event in
            switch event {
            case Lifecycle.Event.ON_CREATE:
                logger.info("Lifecycle(Android): MapView onCreate")
                mapView.onCreate(nil)
            case Lifecycle.Event.ON_START:
                logger.info("Lifecycle(Android): MapView onStart")
                mapView.onStart()
            case Lifecycle.Event.ON_RESUME:
                logger.info("Lifecycle(Android): MapView onResume")
                mapView.onResume()
            case Lifecycle.Event.ON_PAUSE:
                logger.info("Lifecycle(Android): MapView onPause")
                mapView.onPause()
            case Lifecycle.Event.ON_STOP:
                logger.info("Lifecycle(Android): MapView onStop")
                mapView.onStop()
            default:
                // ON_DESTROY는 onDispose에서 한 번만 처리한다.
                break
            }
        }
        lifecycle.addObserver(observer)
        MapInstanceTracker.created(platform: "Android")
        let memoryCallbacks = MapMemoryCallbacks(mapView: mapView)
        context.registerComponentCallbacks(memoryCallbacks)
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
            registerLocation(on: naverMap, state: mapState, context: context, requestPermission: requestPermission) { event in
                currentOnLocationEvent.value(event)
            }
        }

        onDispose {
            mapState.isDisposed = true
            mapState.handler.removeCallbacksAndMessages(nil)
            mapState.listenedMap?.onMapClickListener = nil
            // listenedMap을 쓰므로 카메라 리스너 해제(listenedMap = nil)보다 먼저 한다.
            unregisterLocation(state: mapState)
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
            context.unregisterComponentCallbacks(memoryCallbacks)
            MapInstanceTracker.released(platform: "Android")
            reportDeallocation(of: mapView)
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
        // 재구성마다 드는 비교 비용(M12). 많을 때만 남긴다.
        let compareStart = Date()
        let isMarkersChanged = mapState.requestedMarkers != markers
        if !isMarkersChanged && markers.count >= 1000 {
            logger.info("Perf(Android): 변경 없음 비교 \(markers.count)개 \(elapsedMs(since: compareStart))ms")
        }
        if isMarkersChanged || mapState.requestedSelectedId != selectedMarkerId || mapState.requestedClustering != clustering {
            mapState.requestedMarkers = markers
            mapState.requestedSelectedId = selectedMarkerId
            mapState.requestedClustering = clustering
            let context = view.context
            view.getMapAsync { naverMap in
                applyMarkers(markers, clustering: clustering, to: naverMap, state: mapState, context: context) { id in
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
        if mapState.requestedAppearance != appearance {
            mapState.requestedAppearance = appearance
            view.getMapAsync { naverMap in
                applyAppearance(appearance, to: naverMap, state: mapState)
            }
        }
        if let command = locationCommand, mapState.appliedLocationCommandId != command.id {
            mapState.appliedLocationCommandId = command.id
            let context = view.context
            view.getMapAsync { naverMap in
                applyLocationCommand(command, to: naverMap, state: mapState, context: context, requestPermission: requestPermission) { event in
                    currentOnLocationEvent.value(event)
                }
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
private func applyMarkers(_ markers: [MapMarker], clustering: MapClustering?, to naverMap: NaverMap, state: NaverMapAndroidState, context: Context, onMarkerTap: (String) -> Void) {
    guard !state.isDisposed else {
        return
    }
    let start = Date()
    if state.appliedClustering != clustering {
        switchMarkerMode(to: clustering, naverMap: naverMap, state: state, context: context, onMarkerTap: onMarkerTap)
    }
    let diff = MapMarkerDiff(applied: state.appliedMarkers, markers: markers)
    let diffMs = elapsedMs(since: start)
    guard !diff.isEmpty else {
        return
    }
    if let clusterer = state.clusterer {
        applyClusteredMarkers(diff, to: clusterer, state: state, start: start, diffMs: diffMs)
        return
    }
    // Skip: 클래스가 가진 Dictionary에 반복해서 쓰면 매번 저장소 전체가 복사된다(O(n²), M12) → 지역 사본을 고친 뒤 한 번 대입한다.
    var sdkMarkers = state.sdkMarkers
    var appliedMarkers = state.appliedMarkers
    for id in diff.removedIds {
        sdkMarkers[id]?.map = nil
        sdkMarkers[id] = nil
        appliedMarkers[id] = nil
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
        sdkMarkers[id] = sdkMarker
        appliedMarkers[id] = marker
    }
    for update in diff.updated {
        guard let sdkMarker = sdkMarkers[update.new.id] else {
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
        appliedMarkers[update.new.id] = update.new
    }
    state.sdkMarkers = sdkMarkers
    state.appliedMarkers = appliedMarkers
    logger.info("Marker(Android): \(diff.logDescription(total: state.sdkMarkers.count))")
    logger.info("Perf(Android): 마커 적용 \(diff.logDescription(total: state.sdkMarkers.count)) diff \(diffMs)ms 전체 \(elapsedMs(since: start))ms")
}

/// 일반 ↔ 클러스터링 전환(M12, P13): 지금 올라간 마커를 모두 지우고 `appliedMarkers`를 비워, 이어지는 diff가 전부 새로 추가하게 한다.
private func switchMarkerMode(to clustering: MapClustering?, naverMap: NaverMap, state: NaverMapAndroidState, context: Context, onMarkerTap: (String) -> Void) {
    for marker in state.sdkMarkers.values {
        marker.map = nil
    }
    state.sdkMarkers.removeAll()
    state.clusterer?.clear()
    state.clusterer?.map = nil
    state.clusterer = nil
    state.clusterKeys.removeAll()
    state.appliedMarkers.removeAll()
    state.appliedClustering = clustering
    guard let clustering else {
        logger.info("Cluster(Android): 모드 개별 마커")
        return
    }
    // P13·P14 대응: Clusterer.Builder + leaf 업데이터(캡션·아이콘·탭). 클러스터 마커는 SDK 기본 모양.
    let updater = MapLeafMarkerUpdater(state: state, context: context, onMarkerTap: onMarkerTap)
    let clusterer: Clusterer<MapClusterKey>
    if let minZoom = clustering.minZoom {
        // 인덱싱 줌 제한(iOS와 같은 설정). Android ComplexBuilder에는 화면 거리 설정이 없어 기본값(70)을 쓴다.
        if clustering.screenDistance != 70.0 {
            logger.error("Cluster(Android): minZoom 모드에서는 screenDistance \(clustering.screenDistance)를 무시하고 70을 쓴다")
        }
        clusterer = Clusterer.ComplexBuilder<MapClusterKey>()
            .minClusteringZoom(minZoom)
            .maxClusteringZoom(clustering.maxZoom)
            .minIndexingZoom(minZoom)
            .maxIndexingZoom(clustering.maxZoom)
            .animationDuration(clustering.isAnimated ? Clusterer.DEFAULT_ANIMATION_DURATION_MILLIS : 0)
            .leafMarkerUpdater(updater)
            .build()
    } else {
        clusterer = Clusterer.Builder<MapClusterKey>()
            .screenDistance(clustering.screenDistance)
            .maxZoom(clustering.maxZoom)
            .animate(clustering.isAnimated)
            .leafMarkerUpdater(updater)
            .build()
    }
    clusterer.map = naverMap
    state.clusterer = clusterer
    logger.info("Cluster(Android): 모드 클러스터링 \(clustering.logDescription)")
}

/// 클러스터러에 diff 반영. 갱신은 같은 키를 지우고 다시 넣는다(키 동등성은 id 기준).
private func applyClusteredMarkers(_ diff: MapMarkerDiff, to clusterer: Clusterer<MapClusterKey>, state: NaverMapAndroidState, start: Date, diffMs: Int) {
    // Java 컬렉션 파라미터는 java.util 타입을 채워 넘긴다(M7).
    let removedKeys = ArrayList<MapClusterKey>()
    // 지역 사본을 고친 뒤 한 번 대입한다(Skip Dictionary 복사 비용, M12).
    var clusterKeys = state.clusterKeys
    var appliedMarkers = state.appliedMarkers
    for id in diff.removedIds {
        if let key = clusterKeys[id] {
            removedKeys.add(key)
        }
        clusterKeys[id] = nil
        appliedMarkers[id] = nil
    }
    for update in diff.updated {
        if let key = clusterKeys[update.new.id] {
            removedKeys.add(key)
        }
    }
    let addedKeys = java.util.HashMap<MapClusterKey, Any>()
    for marker in diff.added + diff.updated.map({ $0.new }) {
        let key = MapClusterKey(marker: marker)
        addedKeys.put(key, marker.id)
        clusterKeys[marker.id] = key
        appliedMarkers[marker.id] = marker
    }
    state.clusterKeys = clusterKeys
    state.appliedMarkers = appliedMarkers
    let description = diff.logDescription(total: state.clusterKeys.count)
    let syncMs = elapsedMs(since: start)
    if !removedKeys.isEmpty() {
        clusterer.removeAll(removedKeys)
    }
    // 클러스터러는 백그라운드에서 계산하고 완료 콜백을 준다. 동기 구간과 완료까지를 따로 남긴다.
    clusterer.addAll(addedKeys) {
        logger.info("Perf(Android): 클러스터 적용 \(description) diff \(diffMs)ms 동기 \(syncMs)ms 완료 \(elapsedMs(since: start))ms")
    }
}

private func elapsedMs(since start: Date) -> Int {
    Int((Date().timeIntervalSince(start) * 1000.0).rounded())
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
    state.clusterer?.clear()
    state.clusterer?.map = nil
    state.clusterer = nil
    state.clusterKeys.removeAll()
    state.appliedClustering = nil
    state.requestedClustering = nil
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

// MARK: - Appearance (M9)
/// 바뀐 항목만 SDK에 설정하고, getter로 다시 읽어 로그를 남긴다(iOS와 같은 형식).
private func applyAppearance(_ appearance: ResolvedMapAppearance, to naverMap: NaverMap, state: NaverMapAndroidState) {
    guard !state.isDisposed else {
        return
    }
    let old = state.appliedAppearance
    guard old != appearance else {
        return
    }
    state.appliedAppearance = appearance
    if old?.mapType != appearance.mapType {
        naverMap.mapType = sdkMapType(appearance.mapType)
    }
    for group in MapLayerGroup.allCases {
        let isEnabled = appearance.layers.contains(group)
        // 처음 적용할 때는 SDK 기본값(building만 켬)과 상관없이 모두 명시한다.
        if old == nil || old?.layers.contains(group) != isEnabled {
            naverMap.setLayerGroupEnabled(sdkLayerGroup(group), isEnabled)
        }
    }
    if old?.isNightModeEnabled != appearance.isNightModeEnabled {
        naverMap.isNightModeEnabled = appearance.isNightModeEnabled
        // 타일 로딩 중 배경도 야간 모드에 맞춘다. 상수명의 `DRWABLE`은 SDK 원본 철자다(javap 확인).
        naverMap.setBackgroundResource(appearance.isNightModeEnabled ? NaverMap.DEFAULT_BACKGROUND_DRWABLE_DARK : NaverMap.DEFAULT_BACKGROUND_DRWABLE_LIGHT)
    }
    if old?.isIndoorEnabled != appearance.isIndoorEnabled {
        naverMap.isIndoorEnabled = appearance.isIndoorEnabled
    }
    let uiSettings = naverMap.uiSettings
    if old?.controls != appearance.controls {
        let controls = appearance.controls
        uiSettings.isCompassEnabled = controls.isCompassEnabled
        uiSettings.isScaleBarEnabled = controls.isScaleBarEnabled
        uiSettings.isZoomControlEnabled = controls.isZoomControlEnabled
        uiSettings.isLocationButtonEnabled = controls.isLocationButtonEnabled
        uiSettings.isIndoorLevelPickerEnabled = controls.isIndoorLevelPickerEnabled
    }
    let enabledLayers = MapLayerGroup.allCases.filter { naverMap.isLayerGroupEnabled(sdkLayerGroup($0)) }
    let readControls = MapControls(
        isCompassEnabled: uiSettings.isCompassEnabled,
        isScaleBarEnabled: uiSettings.isScaleBarEnabled,
        isZoomControlEnabled: uiSettings.isZoomControlEnabled,
        isLocationButtonEnabled: uiSettings.isLocationButtonEnabled,
        isIndoorLevelPickerEnabled: uiSettings.isIndoorLevelPickerEnabled
    )
    let description = describeAppearance(mapType: makeMapType(naverMap.mapType), enabledLayers: enabledLayers, isNightModeEnabled: naverMap.isNightModeEnabled, isIndoorEnabled: naverMap.isIndoorEnabled, controls: readControls)
    logger.info("Style(Android): 적용 \(description)")
}

private func sdkMapType(_ type: MapType) -> NaverMap.MapType {
    switch type {
    case .basic:
        return NaverMap.MapType.Basic
    case .navi:
        return NaverMap.MapType.Navi
    case .satellite:
        return NaverMap.MapType.Satellite
    case .hybrid:
        return NaverMap.MapType.Hybrid
    case .terrain:
        return NaverMap.MapType.Terrain
    case .naviHybrid:
        return NaverMap.MapType.NaviHybrid
    case .none:
        return NaverMap.MapType.None
    }
}

private func makeMapType(_ type: NaverMap.MapType) -> MapType {
    switch type {
    case NaverMap.MapType.Navi:
        return MapType.navi
    case NaverMap.MapType.Satellite:
        return MapType.satellite
    case NaverMap.MapType.Hybrid:
        return MapType.hybrid
    case NaverMap.MapType.Terrain:
        return MapType.terrain
    case NaverMap.MapType.NaviHybrid:
        return MapType.naviHybrid
    case NaverMap.MapType.None:
        return MapType.none
    default:
        return MapType.basic
    }
}

private func sdkLayerGroup(_ group: MapLayerGroup) -> String {
    switch group {
    case .building:
        return NaverMap.LAYER_GROUP_BUILDING
    case .transit:
        return NaverMap.LAYER_GROUP_TRANSIT
    case .bicycle:
        return NaverMap.LAYER_GROUP_BICYCLE
    case .traffic:
        return NaverMap.LAYER_GROUP_TRAFFIC
    case .cadastral:
        return NaverMap.LAYER_GROUP_CADASTRAL
    case .mountain:
        return NaverMap.LAYER_GROUP_MOUNTAIN
    }
}

// MARK: - Location (M8)
/// `LocalContext`가 `ContextWrapper`일 수 있어 Activity가 나올 때까지 벗긴다(M8 리뷰).
private func findActivity(_ context: Context) -> Activity? {
    var current: Context? = context
    while let candidate = current {
        if let activity = candidate as? Activity {
            return activity
        }
        current = (candidate as? ContextWrapper)?.baseContext
    }
    return nil
}

private func hasLocationPermission(_ context: Context) -> Bool {
    ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        || ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
}

/// 위치 소스와 모드·위치 리스너를 1회 등록하고 현재 권한을 올린다.
/// Android는 요청 전에는 "미결정"과 "거부"를 구분할 수 없어, 허용이 아니면 `notDetermined`로 올린다.
private func registerLocation(on naverMap: NaverMap, state: NaverMapAndroidState, context: Context, requestPermission: () -> Void, onLocationEvent: (MapLocationEvent) -> Void) {
    guard !state.isDisposed, state.optionChangeListener == nil else {
        return
    }
    if let activity = findActivity(context) {
        // requestCode는 기본 ActivationHook이 권한을 요청할 때만 쓰인다(이 구현은 권한이 있을 때만 모드를 켠다).
        let source = FusedLocationSource(activity, 1008)
        // M9: SDK 현위치 버튼은 권한 확인 없이 모드를 바꾸고, 기본 훅이 ActivityCompat으로 권한을 요청한다.
        // 그 결과는 Skip 앱 셸 MainActivity에서 멈춰 위치가 켜지지 않는다(실측). 훅을 바꿔 래퍼의 권한 요청 흐름(M8)을 타게 한다.
        source.activationHook = FusedLocationSource.ActivationHook { activate in
            if hasLocationPermission(context) {
                activate.run()
                return
            }
            guard !state.isPermissionDenied else {
                logger.error("Location(Android): 위치 권한 거부 상태 → SDK 활성화 요청 무시, 모드 none")
                naverMap.locationTrackingMode = LocationTrackingMode.None
                reportTrackingMode(of: naverMap, state: state, onLocationEvent: onLocationEvent)
                return
            }
            state.pendingActivation = activate
            guard !state.isRequestingPermission else {
                return
            }
            state.isRequestingPermission = true
            logger.info("Location(Android): SDK 활성화 요청 → 권한 요청")
            requestPermission()
        }
        naverMap.locationSource = source
        state.locationSource = source
    } else {
        logger.error("Location(Android): Context가 Activity가 아니어서 FusedLocationSource를 만들 수 없음")
    }
    let optionListener = NaverMap.OnOptionChangeListener {
        reportTrackingMode(of: naverMap, state: state, onLocationEvent: onLocationEvent)
    }
    let locationListener = NaverMap.OnLocationChangeListener { location in
        let userLocation = MapUserLocation(
            coordinate: MapCoordinate(latitude: location.latitude, longitude: location.longitude),
            accuracy: Double(location.accuracy)
        )
        onLocationEvent(MapLocationEvent.locationUpdated(userLocation))
    }
    naverMap.addOnOptionChangeListener(optionListener)
    naverMap.addOnLocationChangeListener(locationListener)
    state.locationMap = naverMap
    state.optionChangeListener = optionListener
    state.locationChangeListener = locationListener
    let authorization = hasLocationPermission(context) ? MapLocationAuthorization.granted : MapLocationAuthorization.notDetermined
    onLocationEvent(MapLocationEvent.authorizationChanged(authorization))
}

private func unregisterLocation(state: NaverMapAndroidState) {
    state.pendingTrackingMode = nil
    state.pendingActivation = nil
    guard let naverMap = state.locationMap else {
        return
    }
    if let listener = state.optionChangeListener {
        naverMap.removeOnOptionChangeListener(listener)
    }
    if let listener = state.locationChangeListener {
        naverMap.removeOnLocationChangeListener(listener)
    }
    naverMap.locationTrackingMode = LocationTrackingMode.None
    // 위치 소스를 떼면 SDK가 deactivate를 불러 위치 갱신을 멈춘다(미검증 → 로그로 확인).
    naverMap.locationSource = nil
    state.locationSource = nil
    state.locationMap = nil
    state.optionChangeListener = nil
    state.locationChangeListener = nil
}

/// SDK의 실제 모드를 읽어 바뀌었을 때만 올린다. option 리스너는 다른 옵션 변경에도 불린다.
private func reportTrackingMode(of naverMap: NaverMap, state: NaverMapAndroidState, onLocationEvent: (MapLocationEvent) -> Void) {
    let mode = makeTrackingMode(naverMap.locationTrackingMode)
    guard state.reportedTrackingMode != mode else {
        return
    }
    state.reportedTrackingMode = mode
    logger.info("Location(Android): SDK 모드 \(mode.rawValue)")
    onLocationEvent(MapLocationEvent.trackingModeChanged(mode))
}

/// 권한이 있으면 바로 적용, 없으면 요청 후 보류한다(none은 항상 적용). 거부 판정은 요청 결과에서 한다.
private func applyLocationCommand(_ command: MapLocationCommand, to naverMap: NaverMap, state: NaverMapAndroidState, context: Context, requestPermission: () -> Void, onLocationEvent: (MapLocationEvent) -> Void) {
    guard !state.isDisposed else {
        return
    }
    state.pendingTrackingMode = nil
    let mode = command.mode
    // 위치 소스 없이 추적 모드를 켜지 않는다(Activity를 못 찾은 경우).
    guard mode == MapLocationTrackingMode.none || state.locationSource != nil else {
        logger.error("Location(Android): 위치 소스 없음 → 모드 \(mode.rawValue) 적용 안 함")
        return
    }
    if mode == MapLocationTrackingMode.none || hasLocationPermission(context) {
        naverMap.locationTrackingMode = sdkTrackingMode(mode)
        reportTrackingMode(of: naverMap, state: state, onLocationEvent: onLocationEvent)
        return
    }
    guard !state.isPermissionDenied else {
        logger.error("Location(Android): 위치 권한 거부 상태 → 모드 \(mode.rawValue) 적용 안 함")
        return
    }
    state.pendingTrackingMode = mode
    guard !state.isRequestingPermission else {
        logger.info("Location(Android): 권한 응답 대기 중 → 보류 모드만 변경 \(mode.rawValue)")
        return
    }
    state.isRequestingPermission = true
    logger.info("Location(Android): 권한 요청 (보류 모드 \(mode.rawValue))")
    requestPermission()
}

private func handlePermissionResult(isGranted: Bool, mapView: MapView, state: NaverMapAndroidState, onLocationEvent: (MapLocationEvent) -> Void) {
    guard !state.isDisposed else {
        return
    }
    state.isPermissionDenied = !isGranted
    onLocationEvent(MapLocationEvent.authorizationChanged(isGranted ? MapLocationAuthorization.granted : MapLocationAuthorization.denied))
    let activation = state.pendingActivation
    state.pendingActivation = nil
    let pendingMode = state.pendingTrackingMode
    state.pendingTrackingMode = nil
    if isGranted {
        if let activation {
            logger.info("Location(Android): 권한 허용 → 보류한 SDK 활성화 실행")
            activation.run()
        }
        if let mode = pendingMode {
            logger.info("Location(Android): 권한 허용 → 보류한 모드 적용 \(mode.rawValue)")
            mapView.getMapAsync { naverMap in
                guard !state.isDisposed else {
                    return
                }
                naverMap.locationTrackingMode = sdkTrackingMode(mode)
                reportTrackingMode(of: naverMap, state: state, onLocationEvent: onLocationEvent)
            }
        }
        return
    }
    if let mode = pendingMode {
        logger.error("Location(Android): 위치 권한 거부 → 모드 \(mode.rawValue) 적용 안 함")
    }
    if activation != nil {
        // SDK가 이미 모드를 바꿔 둔 상태라 none으로 되돌려 상태와 맞춘다.
        logger.error("Location(Android): 위치 권한 거부 → SDK가 켠 모드를 none으로 되돌림")
        mapView.getMapAsync { naverMap in
            guard !state.isDisposed else {
                return
            }
            naverMap.locationTrackingMode = LocationTrackingMode.None
            reportTrackingMode(of: naverMap, state: state, onLocationEvent: onLocationEvent)
        }
    }
}

private func sdkTrackingMode(_ mode: MapLocationTrackingMode) -> LocationTrackingMode {
    switch mode {
    case .none:
        return LocationTrackingMode.None
    case .noFollow:
        return LocationTrackingMode.NoFollow
    case .follow:
        return LocationTrackingMode.Follow
    case .face:
        return LocationTrackingMode.Face
    }
}

private func makeTrackingMode(_ mode: LocationTrackingMode) -> MapLocationTrackingMode {
    switch mode {
    case LocationTrackingMode.NoFollow:
        return MapLocationTrackingMode.noFollow
    case LocationTrackingMode.Follow:
        return MapLocationTrackingMode.follow
    case LocationTrackingMode.Face:
        return MapLocationTrackingMode.face
    default:
        return MapLocationTrackingMode.none
    }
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
