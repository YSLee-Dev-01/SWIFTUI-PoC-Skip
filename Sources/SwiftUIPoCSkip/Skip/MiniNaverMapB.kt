package swift.uipo.cskip

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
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
import com.naver.maps.map.util.MarkerIcons
import skip.lib.Array

/**
 * M14 B안 최소 구현: Kotlin `@Composable`을 직접 작성하고 Swift(`MiniMapView+Android.swift`)에서 호출한다.
 * 기능은 A안 `MiniNaverMapA`와 같다. 공통 Swift 모델(`MapCamera`, `MapMarker`, `MapCameraCommand`)은 트랜스파일된
 * Kotlin 클래스(internal)를 그대로 쓰고, Swift 배열은 `skip.lib.Array`로 받는다.
 */
private class MiniMapBState(var appliedCommandId: Int?) {
    var naverMap: NaverMap? = null
    var sdkMarkers = HashMap<String, Marker>()
    var isDisposed = false
}

@Composable
internal fun MiniNaverMapB(
    modifier: Modifier,
    initialCamera: MapCamera,
    markers: Array<MapMarker>,
    cameraCommand: MapCameraCommand?,
    onMarkerTap: (String) -> Unit,
    onCameraIdle: (MapCamera) -> Unit,
) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val mapView = remember(lifecycle) {
        val target = LatLng(initialCamera.target.latitude, initialCamera.target.longitude)
        MapView(context, NaverMapOptions().camera(CameraPosition(target, initialCamera.zoom)))
    }
    // 지도 생성 전에 있던 명령은 재생하지 않는다(P3).
    val state = remember(mapView) { MiniMapBState(cameraCommand?.id) }
    val currentOnMarkerTap by rememberUpdatedState(onMarkerTap)
    val currentOnCameraIdle by rememberUpdatedState(onCameraIdle)

    DisposableEffect(lifecycle, mapView) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_CREATE -> mapView.onCreate(null)
                Lifecycle.Event.ON_START -> mapView.onStart()
                Lifecycle.Event.ON_RESUME -> mapView.onResume()
                Lifecycle.Event.ON_PAUSE -> mapView.onPause()
                Lifecycle.Event.ON_STOP -> mapView.onStop()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        val idleListener = NaverMap.OnCameraIdleListener {
            val position = state.naverMap?.cameraPosition ?: return@OnCameraIdleListener
            currentOnCameraIdle(MapCamera(MapCoordinate(position.target.latitude, position.target.longitude), position.zoom))
        }
        mapView.getMapAsync { naverMap ->
            if (state.isDisposed) return@getMapAsync
            state.naverMap = naverMap
            naverMap.addOnCameraIdleListener(idleListener)
        }

        onDispose {
            state.isDisposed = true
            state.naverMap?.removeOnCameraIdleListener(idleListener)
            state.sdkMarkers.values.forEach { it.map = null }
            state.sdkMarkers.clear()
            state.naverMap = null
            lifecycle.removeObserver(observer)
            val current = lifecycle.currentState
            if (current.isAtLeast(Lifecycle.State.RESUMED)) mapView.onPause()
            if (current.isAtLeast(Lifecycle.State.STARTED)) mapView.onStop()
            mapView.onDestroy()
        }
    }

    AndroidView(factory = { mapView }, modifier = modifier, update = { view ->
        view.getMapAsync { naverMap ->
            if (state.isDisposed) return@getMapAsync
            syncMiniMarkersB(markers, naverMap, state) { id -> currentOnMarkerTap(id) }
            val command = cameraCommand
            if (command != null && command.id != state.appliedCommandId) {
                state.appliedCommandId = command.id
                applyMiniCommandB(command, naverMap)
            }
        }
    })
}

/** id 기준으로 마커를 추가·삭제·갱신한다(공통 `MapMarkerDiff` 없이 최소 구현). */
private fun syncMiniMarkersB(markers: Array<MapMarker>, naverMap: NaverMap, state: MiniMapBState, onTap: (String) -> Unit) {
    val current = HashMap(state.sdkMarkers)
    val next = HashMap<String, Marker>()
    var created = 0
    var updated = 0
    for (marker in markers) {
        val sdkMarker = current.remove(marker.id)?.also { updated += 1 } ?: Marker().apply {
            val id = marker.id
            icon = MarkerIcons.BLACK
            setOnClickListener { onTap(id); true }
            created += 1
        }
        sdkMarker.position = LatLng(marker.coordinate.latitude, marker.coordinate.longitude)
        sdkMarker.captionText = marker.caption
        sdkMarker.iconTintColor = android.graphics.Color.rgb(marker.red, marker.green, marker.blue)
        sdkMarker.map = naverMap
        next[marker.id] = sdkMarker
    }
    current.values.forEach { it.map = null }
    if (created > 0 || current.isNotEmpty()) {
        logger.info("MiniMap(B): 생성 $created / 삭제 ${current.size} / 유지·갱신 $updated")
    }
    state.sdkMarkers = next
}

private fun applyMiniCommandB(command: MapCameraCommand, naverMap: NaverMap) {
    val move = command.move as? MapCameraMove.MoveToCase ?: return
    val camera = move.associated0
    val animation = if (command.duration > 0.0) CameraAnimation.Easing else CameraAnimation.None
    val update = CameraUpdate.scrollAndZoomTo(LatLng(camera.target.latitude, camera.target.longitude), camera.zoom)
        .animate(animation, (command.duration * 1000.0).toLong())
    naverMap.moveCamera(update)
}
