#if SKIP
import SwiftUI
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import com.naver.maps.geometry.LatLng
import com.naver.maps.map.CameraAnimation
import com.naver.maps.map.CameraPosition
import com.naver.maps.map.CameraUpdate
import com.naver.maps.map.compose.CameraPositionState
import com.naver.maps.map.compose.DisposableMapEffect
import com.naver.maps.map.compose.ExperimentalNaverMapApi
import com.naver.maps.map.compose.Marker
import com.naver.maps.map.compose.NaverMap
import com.naver.maps.map.compose.rememberUpdatedMarkerState
import com.naver.maps.map.util.MarkerIcons

/// M14 C안 최소 구현: 비공식 Compose 래퍼 `io.github.fornewid:naver-map-compose`를 transpiled Swift에서 호출한다.
/// MapView 생성·생명주기 전달·마커 diff는 라이브러리가 한다(`NaverMap`, `Marker` composable).
/// 라이브러리 API 대부분이 `@ExperimentalNaverMapApi`라 opt-in이 필요하다 → Skip `SKIP INSERT`로 어노테이션을 붙인다.
final class MiniMapCState {
    // MARK: - Properties
    var appliedCommandId: Int?

    // MARK: - Init
    init(appliedCommandId: Int?) {
        self.appliedCommandId = appliedCommandId
    }
}

// SKIP INSERT: @OptIn(ExperimentalNaverMapApi::class)
@Composable
func MiniNaverMapC(modifier: Modifier, initialCamera: MapCamera, markers: [MapMarker], cameraCommand: MapCameraCommand?, onMarkerTap: (String) -> Void, onCameraIdle: (MapCamera) -> Void) {
    let cameraState = remember {
        CameraPositionState(position: CameraPosition(LatLng(initialCamera.target.latitude, initialCamera.target.longitude), initialCamera.zoom))
    }
    // 지도 생성 전에 있던 명령은 재생하지 않는다(P3).
    let state = remember { MiniMapCState(appliedCommandId: cameraCommand?.id) }
    let currentOnMarkerTap = rememberUpdatedState(onMarkerTap)
    let currentOnCameraIdle = rememberUpdatedState(onCameraIdle)
    LaunchedEffect(cameraCommand?.id) {
        if let command = cameraCommand, command.id != state.appliedCommandId {
            state.appliedCommandId = command.id
            applyMiniCommandC(command, to: cameraState)
        }
    }

    NaverMap(modifier: modifier, cameraPositionState: cameraState) {
        // 라이브러리에는 idle 콜백이 없다. `cameraPositionState.isMoving`(Compose 상태)을 관찰하면 비애니메이션 이동처럼
        // change와 idle이 같은 프레임에 오는 경우 true → false가 병합되어 idle을 놓친다(실측). → SDK 리스너를 직접 붙인다.
        // `NaverMap`은 compose 함수와 SDK 클래스 이름이 같아 SDK 쪽은 정규화된 이름으로 쓴다.
        DisposableMapEffect(true) { naverMap in
            let idleListener = com.naver.maps.map.NaverMap.OnCameraIdleListener {
                let position = naverMap.cameraPosition
                currentOnCameraIdle.value(MapCamera(target: MapCoordinate(latitude: position.target.latitude, longitude: position.target.longitude), zoom: position.zoom))
            }
            naverMap.addOnCameraIdleListener(idleListener)
            onDispose {
                naverMap.removeOnCameraIdleListener(idleListener)
            }
        }
        for marker in markers {
            key(marker.id) {
                let id = marker.id
                Marker(state: rememberUpdatedMarkerState(position: LatLng(marker.coordinate.latitude, marker.coordinate.longitude)), icon: MarkerIcons.BLACK, iconTintColor: androidx.compose.ui.graphics.Color(marker.red, marker.green, marker.blue), captionText: marker.caption, onClick: { _ in
                    currentOnMarkerTap.value(id)
                    return true
                })
            }
        }
    }
}

// SKIP INSERT: @OptIn(ExperimentalNaverMapApi::class)
private func applyMiniCommandC(_ command: MapCameraCommand, to cameraState: CameraPositionState) {
    guard case .moveTo(let camera) = command.move else {
        return
    }
    let animation = command.duration > 0.0 ? CameraAnimation.Easing : CameraAnimation.None
    let update = CameraUpdate.scrollAndZoomTo(LatLng(camera.target.latitude, camera.target.longitude), camera.zoom)
        .animate(animation, Int64(command.duration * 1000.0))
    cameraState.move(update)
}
#endif
