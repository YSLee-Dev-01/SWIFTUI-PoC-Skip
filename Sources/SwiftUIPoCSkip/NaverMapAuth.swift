import Foundation

/// 네이버 지도 SDK 인증 초기화 (공통 진입점).
///
/// `SwiftUIPoCSkipAppDelegate.onInit()`에서 한 번 호출한다.
/// 플랫폼별 구현(`configurePlatform`)은 `NaverMapAuth+iOS.swift` / `NaverMapAuth+Android.swift`에 있다.
enum NaverMapAuth {
    // MARK: - Properties
    /// docs/Secrets.swift.template의 기본값과 같아야 한다.
    private static let placeholderKeyId = "YOUR_NCP_KEY_ID"

    // MARK: - Method
    static func configure() {
        let ncpKeyId = Secrets.naverNcpKeyId
        guard !ncpKeyId.isEmpty, ncpKeyId != placeholderKeyId else {
            logger.error("NaverMapAuth: Secrets.naverNcpKeyId가 비어 있습니다. docs/Secrets.swift.template을 참고하세요.")
            return
        }
        configurePlatform(ncpKeyId: ncpKeyId)
    }
}
