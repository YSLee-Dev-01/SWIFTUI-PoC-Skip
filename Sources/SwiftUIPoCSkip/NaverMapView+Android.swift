#if SKIP
import SwiftUI
import android.os.Handler
import android.os.Looper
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

/// Android 구현 (A안): transpiled Swift에서 `AndroidView`로 `MapView`를 직접 감싼다.
struct NaverMapPlatformView: View {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(dp). 콘텐츠 패딩과 로고 마진에 px로 변환해 적용한다.
    let contentInsets: EdgeInsets
    /// `MapView`를 만들 때 `NaverMapOptions`로 한 번만 적용한다(P2).
    let initialCamera: MapCamera
    /// id가 바뀔 때만 한 번 적용한다(P3).
    let cameraCommand: MapCameraCommand?
    /// 지도 → Swift 카메라 이벤트(M4).
    let onCameraEvent: (MapCameraEvent) -> Void

    // MARK: - View
    var body: some View {
        ComposeView { context in
            NaverMapAndroidView(modifier: context.modifier, contentInsets: self.contentInsets, initialCamera: self.initialCamera, cameraCommand: self.cameraCommand, onCameraEvent: self.onCameraEvent)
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
func NaverMapAndroidView(modifier: Modifier, contentInsets: EdgeInsets, initialCamera: MapCamera, cameraCommand: MapCameraCommand?, onCameraEvent: (MapCameraEvent) -> Void) {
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
            registerCameraListeners(on: naverMap, state: mapState) { event in
                currentOnCameraEvent.value(event)
            }
        }

        onDispose {
            mapState.isDisposed = true
            mapState.handler.removeCallbacksAndMessages(nil)
            unregisterCameraListeners(state: mapState)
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
        if let command = cameraCommand, mapState.appliedCommandId != command.id {
            mapState.appliedCommandId = command.id
            view.getMapAsync { naverMap in
                applyCameraCommand(command, to: naverMap)
            }
        }
    })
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
