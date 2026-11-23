#if SKIP
import SwiftUI
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.naver.maps.map.MapView

/// Android 구현 (A안): transpiled Swift에서 `AndroidView`로 `MapView`를 직접 감싼다.
struct NaverMapPlatformView: View {
    // MARK: - View
    var body: some View {
        ComposeView { context in
            NaverMapAndroidView(modifier: context.modifier)
        }
    }
}

/// `MapView`에 Activity 생명주기를 전달한다. 전달하지 않으면 지도가 표시되지 않는다(공식 가이드).
///
/// - 관찰자를 등록하면 현재 상태까지의 이벤트(ON_CREATE → ON_START → ON_RESUME)가 순서대로 재생된다.
/// - 화면을 떠날 때(또는 Activity 파괴 시)(onDispose)는 관찰자를 해제하고, 현재 상태에 맞춰 onPause/onStop 후 onDestroy를 호출한다.
/// - onSaveInstanceState / onLowMemory 전달은 M11에서 다룬다.
@Composable
func NaverMapAndroidView(modifier: Modifier) {
    let context = LocalContext.current
    let lifecycle = LocalLifecycleOwner.current.lifecycle
    // lifecycle이 바뀌면 이전 MapView는 onDispose에서 파괴되므로 새로 만든다(파괴된 뷰 재사용 방지).
    let mapView = remember(lifecycle) { MapView(context) }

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

        onDispose {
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

    AndroidView(factory: { _ in mapView }, modifier: modifier)
}
#endif
