#if !SKIP
#if canImport(NMapsMap)
import Foundation
@preconcurrency import NMapsMap

extension NaverMapAuth {
    // MARK: - Method
    static func configurePlatform(ncpKeyId: String) {
        let authManager = NMFAuthManager.shared()
        // delegate는 weak 프로퍼티이므로 싱글턴으로 붙잡아 둔다.
        authManager.delegate = NaverMapAuthDelegate.shared
        authManager.client = NMFNcpKeyClient(ncpKeyId: ncpKeyId)
        logger.info("NaverMapAuth(iOS): NMFNcpKeyClient 설정 완료")
    }
}

/// `NMFAuthManagerDelegate` 수신용 객체. 구현하면 SDK 기본 경고창(UIAlertController)이 뜨지 않는다.
final class NaverMapAuthDelegate: NSObject, @unchecked Sendable {
    // MARK: - Properties
    static let shared = NaverMapAuthDelegate()
}

// MARK: - NMFAuthManagerDelegate
extension NaverMapAuthDelegate: NMFAuthManagerDelegate {
    func authorized(_ state: NMFAuthState, error: Error?) {
        switch state {
        case .authorized:
            logger.info("NaverMapAuth(iOS): 인증 성공")
        case .unauthorized:
            // 401: 키·Bundle ID 오류 / 429: Dynamic Map 미선택·할당량 초과 / 800: 키 미지정
            let code = (error as NSError?)?.code ?? -1
            logger.error("NaverMapAuth(iOS): 인증 실패 code=\(code) error=\(String(describing: error))")
        default:
            // .authorizing / .pending: 중간 상태. 실패가 아니다.
            logger.debug("NaverMapAuth(iOS): 인증 진행 중 state=\(state.rawValue)")
        }
    }
}
#else
extension NaverMapAuth {
    /// macOS 호스트 빌드(`swift build`, `skip test`)용. NMapsMap에 macOS 슬라이스가 없다.
    static func configurePlatform(ncpKeyId: String) {
        logger.info("NaverMapAuth: NMapsMap을 사용할 수 없는 플랫폼이라 인증을 건너뜁니다.")
    }
}
#endif
#endif
