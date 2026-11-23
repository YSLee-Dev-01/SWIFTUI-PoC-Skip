#if SKIP
import Foundation
import com.naver.maps.map.NaverMapSdk

extension NaverMapAuth {
    // MARK: - Method
    static func configurePlatform(ncpKeyId: String) {
        // onInit()은 Application.onCreate()에서 ProcessInfo.launch(applicationContext) 직후에 호출된다.
        let sdk = NaverMapSdk.getInstance(ProcessInfo.processInfo.androidContext)
        // 리스너를 등록하면 SDK 기본 토스트가 뜨지 않는다. 인증 성공 콜백은 Android SDK에 없다.
        // 401: 키·패키지명 오류 / 429: Dynamic Map 미선택·할당량 초과 / 800: 키 미지정
        sdk.onAuthFailedListener = NaverMapSdk.OnAuthFailedListener { exception in
            logger.error("NaverMapAuth(Android): 인증 실패 code=\(exception.errorCode) error=\(exception)")
        }
        sdk.client = NaverMapSdk.NcpKeyClient(ncpKeyId)
        logger.info("NaverMapAuth(Android): NcpKeyClient 설정 완료")
    }
}
#endif
