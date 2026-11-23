import SwiftUI

/// 네이버 지도 공통 진입점.
///
/// M1 범위: 인증 확인용 최소 구현(SDK 기본 카메라, 옵션 없음).
/// 플랫폼 구현은 `NaverMapPlatformView`(`NaverMapView+iOS.swift` / `NaverMapView+Android.swift`)이다.
struct NaverMapView: View {
    // MARK: - View
    var body: some View {
        NaverMapPlatformView()
    }
}
