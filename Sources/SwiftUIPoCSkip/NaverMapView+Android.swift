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
import com.naver.maps.map.NaverMap

/// Android 구현 (A안): transpiled Swift에서 `AndroidView`로 `MapView`를 직접 감싼다.
struct NaverMapPlatformView: View {
    // MARK: - Properties
    /// safe area와 겹친 만큼의 여백(dp). 콘텐츠 패딩과 로고 마진에 px로 변환해 적용한다.
    let contentInsets: EdgeInsets

    // MARK: - View
    var body: some View {
        ComposeView { context in
            NaverMapAndroidView(modifier: context.modifier, contentInsets: self.contentInsets)
        }
    }
}

/// MapView 하나에 대한 여백 적용 상태.
final class NaverMapInsetState {
    // MARK: - Properties
    /// SDK 기본 로고 마진(px, start/top/end/bottom). 첫 적용 전에 읽어 둔다.
    var defaultLogoMargin: [Int]? = nil
    var appliedPadding: [Int]? = nil
}

/// `MapView`에 Activity 생명주기를 전달하고, safe area 여백을 콘텐츠 패딩·로고 마진으로 적용한다.
///
/// - 관찰자를 등록하면 현재 상태까지의 이벤트(ON_CREATE → ON_START → ON_RESUME)가 순서대로 재생된다.
/// - 화면을 떠날 때(또는 Activity 파괴 시)(onDispose)는 관찰자를 해제하고, 현재 상태에 맞춰 onPause/onStop 후 onDestroy를 호출한다.
/// - onSaveInstanceState / onLowMemory 전달은 M11에서 다룬다.
@Composable
func NaverMapAndroidView(modifier: Modifier, contentInsets: EdgeInsets) {
    let context = LocalContext.current
    let lifecycle = LocalLifecycleOwner.current.lifecycle
    // lifecycle이 바뀌면 이전 MapView는 onDispose에서 파괴되므로 새로 만든다(파괴된 뷰 재사용 방지).
    let mapView = remember(lifecycle) { MapView(context) }
    let insetState = remember(mapView) { NaverMapInsetState() }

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
        // recomposition마다 getMapAsync 콜백을 등록하지 않도록, 값이 같으면 먼저 빠진다.
        guard insetState.appliedPadding != padding else {
            return
        }
        view.getMapAsync { naverMap in
            applyInsets(padding: padding, to: naverMap, state: insetState)
        }
    })
}

/// 값이 바뀐 경우에만 콘텐츠 패딩과 로고 마진(기본값 + 패딩)을 적용한다.
private func applyInsets(padding: [Int], to naverMap: NaverMap, state: NaverMapInsetState) {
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
    // setContentPadding(left, top, right, bottom), setLogoMargin(start, top, end, bottom) — 단위 px (API 레퍼런스)
    naverMap.setContentPadding(padding[0], padding[1], padding[2], padding[3])
    uiSettings.setLogoMargin(base[0] + padding[0], base[1] + padding[1], base[2] + padding[2], base[3] + padding[3])
    logger.debug("NaverMapView(Android): padding(px) 적용 L\(padding[0]) T\(padding[1]) R\(padding[2]) B\(padding[3])")
}
#endif
