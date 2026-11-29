#if SKIP
import SwiftUI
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
import com.naver.maps.map.overlay.Marker
import com.naver.maps.map.overlay.Overlay
import com.naver.maps.map.util.MarkerIcons

/// M14 A안 최소 구현: transpiled Swift에서 `AndroidView`로 `MapView`를 감싼다(`NaverMapView+Android.swift`의 축소판).
fileprivate final class MiniMapAState {
    // MARK: - Properties
    var naverMap: NaverMap? = nil
    var sdkMarkers: [String: Marker] = [:]
    var appliedCommandId: Int?
    var isDisposed = false

    // MARK: - Init
    init(appliedCommandId: Int?) {
        self.appliedCommandId = appliedCommandId
    }
}

@Composable
func MiniNaverMapA(modifier: Modifier, initialCamera: MapCamera, markers: [MapMarker], cameraCommand: MapCameraCommand?, onMarkerTap: (String) -> Void, onCameraIdle: (MapCamera) -> Void) {
    let context = LocalContext.current
    let lifecycle = LocalLifecycleOwner.current.lifecycle
    let mapView = remember(lifecycle) {
        let target = LatLng(initialCamera.target.latitude, initialCamera.target.longitude)
        return MapView(context, NaverMapOptions().camera(CameraPosition(target, initialCamera.zoom)))
    }
    // 지도 생성 전에 있던 명령은 재생하지 않는다(P3).
    let state = remember(mapView) { MiniMapAState(appliedCommandId: cameraCommand?.id) }
    let currentOnMarkerTap = rememberUpdatedState(onMarkerTap)
    let currentOnCameraIdle = rememberUpdatedState(onCameraIdle)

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
                break
            }
        }
        lifecycle.addObserver(observer)
        let idleListener = NaverMap.OnCameraIdleListener {
            guard let position = state.naverMap?.cameraPosition else {
                return
            }
            currentOnCameraIdle.value(MapCamera(target: MapCoordinate(latitude: position.target.latitude, longitude: position.target.longitude), zoom: position.zoom))
        }
        mapView.getMapAsync { naverMap in
            guard !state.isDisposed else {
                return
            }
            state.naverMap = naverMap
            naverMap.addOnCameraIdleListener(idleListener)
        }

        onDispose {
            state.isDisposed = true
            state.naverMap?.removeOnCameraIdleListener(idleListener)
            for marker in state.sdkMarkers.values {
                marker.map = nil
            }
            state.sdkMarkers = [:]
            state.naverMap = nil
            lifecycle.removeObserver(observer)
            let current = lifecycle.currentState
            if current.isAtLeast(Lifecycle.State.RESUMED) {
                mapView.onPause()
            }
            if current.isAtLeast(Lifecycle.State.STARTED) {
                mapView.onStop()
            }
            mapView.onDestroy()
        }
    }

    AndroidView(factory: { _ in mapView }, modifier: modifier, update: { view in
        view.getMapAsync { naverMap in
            guard !state.isDisposed else {
                return
            }
            syncMiniMarkersA(markers, on: naverMap, state: state) { id in
                currentOnMarkerTap.value(id)
            }
            if let command = cameraCommand, command.id != state.appliedCommandId {
                state.appliedCommandId = command.id
                applyMiniCommandA(command, to: naverMap)
            }
        }
    })
}

/// id 기준으로 마커를 추가·삭제·갱신한다(공통 `MapMarkerDiff` 없이 최소 구현).
private func syncMiniMarkersA(_ markers: [MapMarker], on naverMap: NaverMap, state: MiniMapAState, onTap: @escaping (String) -> Void) {
    var current = state.sdkMarkers
    var next: [String: Marker] = [:]
    var created = 0
    var updated = 0
    for marker in markers {
        let sdkMarker: Marker
        if let existing = current.removeValue(forKey: marker.id) {
            sdkMarker = existing
            updated += 1
        } else {
            sdkMarker = Marker()
            let id = marker.id
            sdkMarker.icon = MarkerIcons.BLACK
            sdkMarker.onClickListener = Overlay.OnClickListener { _ in
                onTap(id)
                return true
            }
            created += 1
        }
        sdkMarker.position = LatLng(marker.coordinate.latitude, marker.coordinate.longitude)
        sdkMarker.captionText = marker.caption
        sdkMarker.iconTintColor = android.graphics.Color.rgb(marker.red, marker.green, marker.blue)
        sdkMarker.map = naverMap
        next[marker.id] = sdkMarker
    }
    for marker in current.values {
        marker.map = nil
    }
    if created > 0 || !current.isEmpty {
        logger.info("MiniMap(A): 생성 \(created) / 삭제 \(current.count) / 유지·갱신 \(updated)")
    }
    state.sdkMarkers = next
}

private func applyMiniCommandA(_ command: MapCameraCommand, to naverMap: NaverMap) {
    guard case .moveTo(let camera) = command.move else {
        return
    }
    let animation = command.duration > 0.0 ? CameraAnimation.Easing : CameraAnimation.None
    let update = CameraUpdate.scrollAndZoomTo(LatLng(camera.target.latitude, camera.target.longitude), camera.zoom)
        .animate(animation, Int64(command.duration * 1000.0))
    naverMap.moveCamera(update)
}
#endif
