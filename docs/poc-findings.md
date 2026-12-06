# PoC 검증 결과 (Skip 실사용: 네이버 지도 · 로컬 DB)

- 1단계 M1~M14: 네이버 지도 SDK 연동. 2026-11-29 완료
- 2단계 D1~D4: 로컬 DB(SkipSQL). 2026-11-30 추가, 2026-12-04 완료 (D1 2026-12-01, D2 2026-12-02, D3 2026-12-03, D4 2026-12-04)
- 본 프로젝트 DB 요구사항(2026-12-05 확인): 암호화 불필요, 전문 검색(FTS) 불필요, 데이터 1만 개 이하, 서버 동기화 없음 → **SkipSQL(시스템 SQLite) 확정**, SkipSQLPlus 미사용, 추가 검증 항목 없음. D1 걸림돌(minSdk 28 시스템 SQLite 3.22)은 SQL을 3.22 문법으로 제한해 대응한다

항목별 상세는 `docs/poc/{ID}.md`에 있다.
상태: ⬜ 미착수 / 🟡 진행 중 / ✅ 성공 / ⚠️ 우회로 성공 / ❌ 불가

| ID | 단계 | 항목 | 상태 | 요약 |
|---|---|---|---|---|
| M1 | 기본 | SDK 설치·빌드(iOS SPM / Android Gradle) + 인증 성공 | ✅ | 양 플랫폼 설치·빌드·인증·타일 표시 성공. macOS 호스트 빌드(`swift build`/`skip test`)는 SDK SPM 매니페스트 문제로 실패하며, 범위에서 제외했다 |
| M2 | 기본 | SwiftUI 화면 안에 지도 표시 (크기·safe area·회전) | ⚠️ | 전체 화면 기본 + 로고 마진·콘텐츠 패딩 자동 적용이 양쪽에서 동작. Android는 Skip safe area 의미 차이를 우회(인접성 보정, 가장자리에 닿지 않으면 `ignoresSafeArea: false`). 회전 시 지도 유지·여백 재계산 확인 |
| M3 | 기본 | Swift 상태 → 지도: 카메라 이동/줌/애니메이션 | ✅ | `NaverMapState`(@Observable) + 토큰 명령. 같은 7개 명령의 완료 좌표·줌이 양쪽에서 완전히 일치, 취소 동작도 동일. iOS는 크기 0 뷰 초기 카메라 오차를 임시 프레임으로 보정 |
| M4 | 기본 | 지도 → Swift 상태: 카메라 변경 이벤트로 중심 좌표·줌 반영 | ⚠️ | `MapCameraEvent`(ready/changing/idle/destroyed) → `NaverMapState`(`camera` idle + `liveCamera` 실시간 + 원인). 7개 명령 idle 값 양쪽 완전 일치, gesture/control/developer 원인 일치. Android는 리사이즈(회전) 시 `onCameraIdle` 누락을 100ms 합성으로 우회 |
| M5 | 기본 | 마커 추가/삭제/갱신, 탭 이벤트 → SwiftUI 상태·sheet | ✅ | `NaverMapView(markers:onMarkerTap:onMapTap:)` + 공통 `MapMarkerDiff`(id 기준). 8단계 시나리오 diff 로그 양쪽 완전 일치, 마커 탭 → sheet → 수정/삭제 왕복, 마커 탭 소비(P5) 확인. 트랜스파일 문제 0건 |
| M6 | 기본 | 정보창, 커스텀 마커 이미지 (공통 에셋 사용 가능 여부) | ⚠️ | 검정 아이콘 + 틴트로 지정색과 픽셀 오차 0. 공통 `Module.xcassets` 에셋 하나를 양쪽에서 사용(Android는 Skip 에셋 경로 의존 + 크기 보정 우회). 정보창 열기·닫기·텍스트 갱신·탭이 `selectedMarkerId`로 동작하고 15단계 로그 양쪽 일치. 정보창 탭 → sheet 양쪽 확인 |
| M7 | 실사용 | 오버레이: 폴리라인/폴리곤/원/경로선 | ✅ | `NaverMapView(overlays:)` + 공통 `MapOverlayDiff`. 15단계 로그 양쪽 글자 단위 동일, 두께 6±0.3, 반투명 합성색 차이 0~1, 점선·경로선 진척률 일치. 첫 빌드부터 런타임 문제 0건 |
| M8 | 실사용 | 현위치 표시 + 권한 요청 흐름 (LocationTrackingMode) | ✅ | `NaverMapState.setLocationTracking`(토큰) + SDK option 콜백으로 실제 모드 반영. 권한 미결정 → 요청 → 허용 시 적용 / 거부 시 에러 로그, 두 경로의 로그가 양쪽에서 정규화 후 동일. API 이동 시 follow → noFollow 자동 전환 반영. Android는 SDK 권한 경로 대신 Compose ActivityResult로 직접 요청 |
| M9 | 실사용 | 지도 유형·레이어·야간 모드(다크 모드 연동)·기본 UI 컨트롤 | ✅ | `NaverMapView(appearance:)` + 바뀐 항목만 적용. 13단계 getter 재조회 로그 양쪽 동일, 실행 중 시스템 다크 모드 전환이 `nightMode = .system`으로 즉시 반영. iOS는 컨트롤을 위해 루트를 `NMFNaverMapView`로 교체. Android SDK 현위치 버튼의 권한 결과 미전달(M8 우려)을 `activationHook`으로 해결 |
| M10 | 실사용 | SwiftUI 조합: ZStack 오버레이 UI, NavigationStack push/pop, TabView 전환, sheet, 스크롤 제스처 충돌 | ⚠️ | 실제 터치(idb/adb)로 검증. Android는 ① 카드 배경 터치가 지도로 넘어가고 ② ScrollView·sheet가 지도 드래그를 함께 가져갔다 → 카드 `.onTapGesture`, `TouchClaimingMapView`(requestDisallowIntercept)로 우회 후 iOS와 동일. Android는 push·탭 이탈 시 지도를 해제하므로 공통 카메라 복원(`creationCamera`) 추가. 탭 5개 + Lab(NavigationStack)으로 iOS "더보기"·Android ⚠️ 아이콘 해소 |
| M11 | 실사용 | 생명주기: 백그라운드/포그라운드 전환, 화면 이탈 시 해제·메모리 누수 | ✅ | 백그라운드 → 복귀: 양쪽 모두 지도·카메라 유지, 백그라운드 중 위치 갱신 중단 후 복귀 시 재개. 생성/해제 반복(iOS 40회, Android 60회)에서 SDK 뷰 객체가 모두 해제되고 메모리 증가폭이 수렴. Android `onLowMemory`는 `ComponentCallbacks2`로 전달, `onSaveInstanceState`는 공통 상태로 대체. iOS는 NavigationStack에 쌓인 지도를 모두 유지한다(지도당 60~78MB) |
| M12 | 비용 | 성능: 마커 1,000개 이상, 클러스터링 | ⚠️ | 공통 diff로 5,000개 적용: iOS 24~36ms, Android 59~101ms. Android는 처음 1.7초가 걸렸는데, Skip 컬렉션 함정(클래스 프로퍼티 쓰기마다 전체 복사, `Set.insert` O(n))을 고쳐 17배 빨라졌다. 클러스터링은 `NaverMapView(clustering:)`로 양쪽에서 동작하고 leaf 탭도 올라온다. iOS `NMCClusterer`는 기본 설정에서 5,000개에 27초가 걸려, 인덱싱 줌을 제한하면(`minZoom`) 51ms. 클러스터 모드에서는 정보창 미지원 |
| M13 | 비용 | Release 빌드(R8), 앱 크기 증가량, 빌드 시간 | ✅ | 코드·R8 규칙 변경 없이 Release가 양쪽에서 동작한다(카메라 결과 M3와 일치, 마커·오버레이·현위치·클러스터링 확인, Android 크래시 0). 크기(SDK 추가 전 템플릿 대비): iOS `.app` +14.3MB(NMapsMap 13.0MB), Android 유니버설 APK +97.8MB(`libnavermap.so` ABI 4종 95.6MB) / arm64만 +27MB(전송 추정 +8MB 안팎). dex 15.7MB 중 Skip 런타임이 5.6MB(keep 규칙). 공통 코드 수정 후 빌드는 iOS 12s, 양쪽 27s. map-sdk에서 R8 stack map 경고 612건(향후 R8 위험) |
| M14 | 비용 | 개발 경험: 공통 코드와 플랫폼별 코드 비율, Android A/B/C안 비교, 디버깅 난이도 | ✅ | 지도 래퍼는 공통 23% / iOS 33% / Android 42%(SDK 호출부는 공유 안 됨), 데모 화면은 99% 공통. 같은 기능의 최소 지도를 A(Swift 128줄)·B(Kotlin 102줄)·C(naver-map-compose 51줄)로 만들어 같은 시나리오 로그가 iOS와 일치. C는 idle 누락(Compose 상태 병합)을 SDK 리스너로 우회했고 정보창·클러스터러가 없어 미채택 → **A안 유지, B는 부분 도입**. Skip 문제 14건 중 10건이 런타임에만 드러나 양 플랫폼 로그 비교가 핵심 디버깅 수단. (M13 크기 수치는 C 라이브러리 추가 전 기준, 추가 후 Release APK +147KB) |
| D1 | 기본 | SkipSQL 설치·빌드 + CRUD, 모델 매핑, 트랜잭션, 마이그레이션. SkipSQL / SkipSQLPlus 선택 | ✅ | SkipSQL 0.16.1, 플랫폼별 코드 0줄로 양쪽 12/12 통과(CRUD·SQLCodable·커밋/롤백·v1→v2·다운그레이드 차단). SQLite iOS 3.51.0 / Android API 34 3.39.2. SkipSQL 채택, Plus는 암호화·FTS·JSON·UPSERT가 minSdk 28~33에서 필요할 때만(Plus 빌드는 NDK 미설치로 미검증) |
| D2 | 기본 | DB → SwiftUI 상태: actor 기반 DB 접근 + `@Observable` 저장소, 쓰기 후 화면 갱신, 재시작 후 유지 | ✅ | `actor PlaceRepository`(메인 밖 직렬) + SkipSQL `onUpdate` 훅 → 버전 붙은 알림 → `@MainActor @Observable` 상태 재조회. 플랫폼별 코드 0줄, 양쪽 시나리오 5단계·외부 쓰기·재시작 후 유지 통과(반영 20~70ms). Skip은 `[weak self]` 무시·`defer` 안 suspend 불가 → 명시 해제·do/catch |
| D3 | 실사용 | 지도 연동: DB 장소 → 마커 표시, 마커 탭 → 수정·삭제 → DB 저장 → 지도 반영 | ✅ | 저장소(D2) + 지도 래퍼(M5)를 조합, 새 플랫폼 코드 0줄. 실제 마커 탭 → sheet 편집·삭제, 추가 모드 지도 탭 → 추가가 DB → 훅 → 마커 diff(생성/갱신/삭제 1:1)로 양쪽 반영(20~56ms). 지도 + 목록 패널 2개 구독 동시 갱신, 재진입 시 해제·재구독. Android는 `ignoresSafeArea: false` 필요(M2) |
| D4 | 비용 | 성능(대량 insert/query)·동시성, 앱 크기 증가량, Release(R8) | ✅ | Release 1만 개: 일괄 insert iOS 0.1s / Android 0.6s, `fetchAll` 15 / 90ms, LIKE·마커 변환 ≤ 17ms(마커 캐시 불필요). 행마다 커밋은 행당 0.5 / 1.4ms → 트랜잭션 필수. actor 하에서 동시 쓰기·읽기 오류 0. 크기 iOS +1.0MB·APK 전송 +0.5MB(SQLite는 OS 것). R8에서 D1~D4 통과(규칙 추가 없음). Skip은 View async 메서드를 Android에서 백그라운드로 돌린다 → `@MainActor` 명시 |

## 안 되는 것 / 걸림돌 목록

| 항목 | 문제 | 분류 | 상태 |
|---|---|---|---|
| M1 | `SPM-NMapsMap` 매니페스트가 macOS 버전을 선언하지 않는다(10.13). 의존하는 `NMapsGeometry`(macOS 11)와 충돌해서 `swift build`/`skip test`가 패키지 그래프 검증에서 실패한다 | SDK 한계 | 범위 제외(macOS 미지원). `skip test`(패리티 테스트)를 쓸 수 없다 |
| M1 | `skip app launch`가 아티팩트 경로를 잘못 계산한다(`…/SWIFTUI-PoC-Skip/SWIFTUI-PoC-Skip/.build/…`) | Skip 도구/설정 (조사 중) | 우회: `xcodebuild SKIP_ACTION=launch` + `simctl` |
| M1 | Android에서 SF Symbol `map.fill`이 ⚠️ 아이콘으로 표시된다 | Skip 한계 | M10 해소: SkipUI 매핑 표의 심볼 사용(`#if SKIP` 분기) |
| M1 | 양 플랫폼의 SDK 기본 카메라 위치가 다르다(iOS 정자동 / Android 서울시청) | SDK 차이 | M3에서 초기 카메라를 명시 |
| M2 | Skip(Android) `GeometryProxy.safeAreaInsets`가 가장자리에 닿지 않은 뷰에도 창 기준 inset을 돌려준다(SwiftUI와 의미 다름) | Skip 한계 | 우회: 위·왼쪽 인접성 보정. 아래·오른쪽은 판별 불가 |
| M2 | Skip(Android)이 가장자리에 닿지 않은 뷰에도 `.ignoresSafeArea()` 확장을 적용해 형제 뷰(푸터)를 덮는다 | Skip 한계 | 우회: 그런 레이아웃은 `ignoresSafeArea: false`. M10에서 기본값 재검토 |
| M2 | `max(0, Double)`의 `0`이 Kotlin `Int`로 트랜스파일되어 컴파일 실패 / `.monospacedDigit()` 미지원 | Skip 한계 | `0.0` 사용 / 제거 |
| M2 | (M1 건 해소) Android 지도 상태바 침범은 `ComposeView`를 TabView 직속 콘텐츠로 둘 때만 생기고, `GeometryReader`로 감싼 현재 구조에서는 생기지 않는다 | Skip 동작(원인 세부 미검증) | 해소 |
| M2 | iOS 시뮬레이터 회전 자동화 불가(osascript 키 입력 권한 거부, simctl 회전 명령 없음) | 설정(로컬 권한) | 수동 확인 |
| M3 | iOS `NMFMapView(frame: .zero)`에서 초기 `moveCamera` 시 좌표 오차(약 120m) | SDK 한계 | 임시 프레임 320×320으로 해결 |
| M3 | iOS `easing`(in-out) 없음 / `cameraUpdateWithZoomBy` 없음 | SDK 차이 | `.easeIn` 대응 / `NMFCameraUpdateParams.zoom(by:)` |
| M3 | Kotlin에서 연관값 enum `String(describing:)`이 객체 해시로 출력 | Skip 한계 | `logDescription` 직접 구현 |
| M3 | Android `AndroidView(factory:)`는 MapView 교체를 반영하지 않을 수 있음 / `onSaveInstanceState`·`onLowMemory` 미전달 | Compose 동작 / 범위 밖 | M11 해소: `onLowMemory`는 `ComponentCallbacks2`로 전달, `onSaveInstanceState`는 공통 상태로 대체 |
| M4 | Android `MapView` 리사이즈(회전) 시 `onCameraChange(developer, false)`만 오고 `onCameraIdle`이 오지 않는다(iOS는 옴) | SDK 한계 | 우회: 100ms 동안 idle·후속 change가 없으면 idle 합성. 임계값은 에뮬레이터 기준 |
| M4 | iOS `cameraIsChanging`이 Android `onCameraChange`보다 2~9배 자주 호출된다 / `animated` 인자 없음 | SDK 차이 | 그대로 둠(프레임 단위로 합쳐짐) / will 값 재사용 |
| M4 | `keepCamera = true` 패딩 변경은 카메라 이벤트를 내지 않아 `contentPadding` 원인이 관찰되지 않는다 | SDK 사양 | 기록만 |
| M5 | `iconTintColor`가 기본 아이콘에 색을 덧입혀 지정색과 다르게 보인다(양쪽 동일) | SDK 사양 | M6(커스텀 아이콘)에서 확인 |
| M6 | Android에서 공통 에셋을 읽는 API가 없어, Skip이 assets에 복사하는 경로(`swift/uipo/cskip/Resources/Module.xcassets/…`)를 하드코딩해 `fromAsset`으로 읽는다 | Skip 한계 | 우회(경로 상수 1곳). 규칙이 바뀌면 런타임에 깨짐 |
| M6 | Android `fromAsset` 비트맵이 원본 px로 그려져 iOS보다 약 14% 크다 | SDK 차이 | 우회: 마커 크기 px÷3×density |
| M6 | Kotlin companion static은 선언 순서대로 초기화 → 뒤에 선언된 static 참조 시 NPE(앱 시작 크래시, iOS는 정상) | Skip 한계 | 선언 순서로 해결. 컴파일 타임에 안 잡힘 |
| M6 | 정보창 기본 스타일(크기·글자)이 플랫폼마다 다르다 | SDK 차이 | 기록만 |
| M7 | iOS 폴리곤 테두리는 정수 pt만 받는다(원·폴리라인은 소수 가능) | SDK 한계 | 정수 두께 사용 |
| M7 | Android `setPattern(int...)` 가변 인자에 Swift 배열을 펼쳐 넘길 수 없다 / Skip `Array.kotlin()`은 `MutableList<*>` | Skip 한계 | 점선 dash/gap 한 쌍 + 개별 인자, `ArrayList<LatLng>` 직접 생성 |
| M7 | (관찰) Android 데모 상단 bordered 버튼 아래쪽이 지도에 가려 보임 | Skip 한계(M2 확장) | M10 해소: 맞닿은 가장자리로만 `ignoresSafeArea(edges:)` |
| M8 | Android `FusedLocationSource` 기본 권한 경로는 Activity `onRequestPermissionsResult` 전달이 필요한데, Skip 앱 셸은 전달하지 않는다 | Skip 앱 셸 구조 | 우회: Compose `rememberLauncherForActivityResult`로 직접 요청 후 모드 적용 |
| M8 | Skip이 `arrayOf`를 `skip.lib.Array`로 해석해 Java `String[]`에 넘길 수 없다 | Skip 한계 | `kotlin.arrayOf(...)` |
| M8 | Android 권한 요청이 겹치면 앞 요청이 빈 결과로 끝난다 / 거부 후 재요청 시 창을 다시 띄운다(iOS는 안 띄움) | 플랫폼 차이 | 요청 중 플래그, 빈 결과 = 취소, 거부 후 재요청 안 함 |
| M8 | iOS `CLLocationManagerDelegate`와 `NMFLocationManagerDelegate`의 셀렉터가 같아 한 객체에서 함께 채택할 수 없다 | SDK 설계 | 권한 delegate 객체 분리 |
| M8 | iOS `NMFMapView`에 현위치 버튼 속성이 없다(`NMFNaverMapView`/`NMFLocationButton`에만 있음) | SDK 차이 | SwiftUI 버튼. SDK 컨트롤은 M9 |
| M9 | iOS `NMFMapView`에는 UI 컨트롤이 없다(`NMFNaverMapView`에만 있음) / SDK 기본 컨트롤 값이 플랫폼마다 다르다 | SDK 차이 | 루트를 `NMFNaverMapView`로 교체, 공통 기본값(모두 끔) 명시 |
| M9 | Android SDK 현위치 버튼: 권한 결과가 Skip `MainActivity`에서 멈춰 위치가 켜지지 않고 모드만 follow로 남는다 | Skip 앱 셸 구조 + SDK 설계 | `FusedLocationSource.activationHook`으로 래퍼 권한 흐름에 연결 |
| M9 | 야간 모드가 basic에도 적용된다(SDK 문서에는 지원 유형 목록이 없다) | SDK 문서 | 실측 기록 |
| M9 | (관찰) iOS `TabView`는 탭 6개 이상이면 "더보기"로 접는다. Android(Skip)는 모두 표시한다 | SwiftUI/Skip 차이 | M10 |
| M9 | (M10 확인) iOS 루트 교체 후 지도·마커 탭 정상. iOS SDK 현위치 버튼은 SDK 권한 창에서 허용해도 다시 눌러야 켜진다(Android는 훅으로 즉시) | SDK 동작 차이 | 기록 |
| M10 | Android: `MapView`가 처리한 드래그를 부모 Compose(ScrollView·sheet)도 받아 함께 스크롤·닫힘 | Compose 상호운용 | 우회: `TouchClaimingMapView`(ACTION_DOWN에서 `requestDisallowInterceptTouchEvent`). Compose 소비 방식은 지도 제스처까지 취소돼 실패 |
| M10 | Android: 포인터 입력 없는 SwiftUI 뷰의 터치가 아래 `AndroidView`로 넘어감(iOS는 막힘) | Skip/Compose 차이 | 우회: 지도 위 카드에 `.onTapGesture { }` |
| M10 | Skip: `.contentShape` 미지원 / `View` 확장 함수는 접근 제어와 무관하게 Kotlin public | Skip 한계 | 사용 안 함 / `.modifier(...)` 직접 사용 |
| M10 | Android(Skip)는 push·탭 이탈 시 지도를 해제(iOS는 유지) → 재생성 시 카메라 초기화 | Skip/Compose 구조 | 공통 `creationCamera` 복원. M11 측정: iOS는 쌓인 지도 1개당 60~78MB |
| M10 | Skip `ignoresSafeArea`의 아래·오른쪽 확장은 여전히 판별 불가 | Skip 한계 | 알려진 한계. 가장자리에 닿지 않는 레이아웃은 `ignoresSafeArea: false` |
| M11 | Android `onLowMemory`가 Compose로 오지 않는다(Skip `MainActivity`는 AppDelegate 로그만 남김) | Skip 앱 셸 구조 | `context.registerComponentCallbacks(ComponentCallbacks2)`로 MapView에 전달 |
| M11 | Android `onSaveInstanceState`를 `AndroidView` 속 MapView에 전달할 경로가 없다. 프로세스 종료 후 복원하면 `@AppStorage`만 남고 NavigationStack 경로와 화면 상태는 초기화된다 | Compose/Skip 구조 | 전달하지 않음(iOS 기본 동작과 같음) |
| M11 | iOS는 NavigationStack에 쌓인 지도를 모두 유지해 지도 1개당 60~78MB가 든다(Android는 1개만 유지) | SwiftUI 동작 | 기록. 지도 화면을 연속 push하는 흐름이면 주의 |
| M11 | (자동화) Android `am start -n`으로 복귀하면 새 Activity가 생긴다 / iOS 메모리 경고를 CLI로 보낼 수 없다 | 도구 | 런처 인텐트 사용 / 미검증 |
| M12 | Skip: 클래스 프로퍼티 컬렉션에 반복해서 쓰면(`state.dict[k] = v`, `self.array.append`) 쓸 때마다 저장소 전체가 복사된다(sref 공유 → 쓰기 때 복사). 5,000개에서 메인 스레드 1~2초 멈춤 | Skip 한계 | 지역 사본을 고친 뒤 한 번 대입. 컴파일러가 잡지 못하는 성능 함정 |
| M12 | Skip: `Set.insert`가 `indexOf` 선형 탐색이라 O(n) | Skip 한계 | 큰 집합은 `Dictionary`. `MapOverlayDiff`에도 같은 패턴이 남아 있다(개수가 적어 보류) |
| M12 | iOS `NMCClusterer` 기본 설정(인덱싱 줌 0~20)은 1,000개 1.2초, 5,000개 27초(Android 0.1~0.3초). 원인은 SDK 내부 `NMCBulkDistanceStrategy` | SDK 한계 | `MapClustering.minZoom` → ComplexBuilder로 인덱싱 줌 제한(10~16에서 51ms) |
| M12 | 클러스터 모드에서는 정보창(`selectedMarkerId`)을 붙일 수 없다 / Android ComplexBuilder에는 화면 거리 설정이 없다 | SDK 구조 | 미지원으로 문서화 / 줌 제한 모드는 70 고정 |
| M13 | R8이 map-sdk jar에 "Expected stack map table… later version of R8 may assume not reachable" 경고 612건 | SDK 한계 | 현재 영향 없음. AGP/R8 업그레이드 때 Release 실행 재확인 |
| M13 | `libnavermap.so` ABI 4종으로 유니버설 APK 112.8MB | SDK 특성 | AAB(ABI 분할) 배포 전제. arm64 단독 42.0MB |
| M13 | `SKIP_ACTION=build`는 Release APK를 만들지 않는다 / 새 SPM 경로에서 skipstone 플러그인 검증 실패 | Skip 도구 / 설정 | `SKIP_ACTION=assemble` / `-skipPackagePluginValidation -skipMacroValidation` |
| M14 | C안(naver-map-compose): `isMoving` 관찰로는 비애니메이션 이동의 idle을 놓친다 / 첫 idle 없음 / 정보창·클러스터러 없음 / 대부분 Experimental API | 라이브러리 설계·범위 | `DisposableMapEffect`로 SDK 리스너 직접 사용, `// SKIP INSERT: @OptIn(...)`. 미채택 |
| M14 | B안: Kotlin에서 공통 Swift 모델을 쓰려면 Skip 생성 형태(`skip.lib.Array`, `MoveToCase.associated0`)에 의존 | Skip 한계 | 생성 `.kt`를 보고 맞춤. Skip 업그레이드 때 깨질 수 있음 |
| D1 | Kotlin에서 `Int64 == 정수 리터럴`이 `Long == Int`로 컴파일 실패(iOS 빌드는 통과) | Skip 한계 | `Int64(n)`으로 명시 |
| D1 | SkipSQL `migrate`는 DB가 앱보다 새 스키마면 Swift 범위 트랩(크래시) | 라이브러리 설계 | 래퍼에서 `userVersion` 비교 후 `newerSchema` throw |
| D1 | iOS `Date`를 REAL(1970 기준)로 왕복하면 `==`가 false(Android는 true) | 플랫폼 차이 | 허용 오차 비교 또는 정수 ms 저장 |
| D1 | minSdk 28 기기의 시스템 SQLite(문서상 3.22)에는 UPSERT·RETURNING·DROP COLUMN·JSON이 없다(미검증) | 플랫폼 특성 | SQL을 3.22 문법으로 제한하거나 SkipSQLPlus. Plus 빌드는 NDK 필요(미설치, 미검증) |
| D2 | Skip은 `[weak self]`를 무시한다(Kotlin `this?.`·`if (this == null)` = 강한 참조). 싱글턴이 화면 상태를 붙잡는다(iOS와 다름) | Skip 한계 | 구독 id + `stop()` 명시 해제 |
| D2 | Skip은 `defer`를 일반 람다로 바꿔 그 안의 actor·async 호출이 Kotlin 컴파일 실패(iOS는 통과) | Skip 한계 | do/catch 헬퍼 |
| D2 | Skip(Android) `@AppStorage`에 쓴 직후 같은 흐름에서 읽으면 이전 값 | Skip 한계 | 지역 값 사용 |
| D2 | update 훅은 같은 연결의 쓰기만 알린다 / 조건 없는 DELETE는 훅 없음(truncate 최적화) / 롤백돼도 호출됨 | SQLite 사양 | 단일 연결(`PlaceRepository.shared`), `DELETE … WHERE 1`, 실패 시에도 개수 비움 |
| D3 | Android 지도가 아래 목록 패널·탭바까지 덮음 | Skip 한계(M2 재확인) | `NaverMapView(ignoresSafeArea: false)` |
| D3 | `onDisappear`의 `stop`이 재진입한 화면의 `start` 뒤에 도착하면 구독이 끊길 수 있음 | 동시성 설계 | `session` 토큰 + `stop(session:)` (재현 미확인) |
| D4 | Skip(Android)은 SwiftUI View를 MainActor로 보지 않아 View의 `async` 메서드를 `withContext(Dispatchers.Default)`에서 돌린다(iOS는 메인). `Task { @MainActor in }`만으로는 부족 | Skip 한계 | `@MainActor private extension`으로 명시. 기존 D2·D3·M 데모 7개 화면에도 적용(2026-12-06, 시나리오 결과 변화 없음) |
| D4 | 행마다 커밋하면 Android 행당 ~1.4ms / iOS ~0.5ms(묶음 대비 23~50배) | SQLite 특성 | 트랜잭션(`addBatch`) |
| D4 | Android 일괄 insert가 iOS의 약 6배(1만 개 0.6s) | SkipFFI(JNA) 추정(미검증) | 1만 개 규모는 그대로 둠 |
| D4 | JNA `libjnidispatch.so`가 ABI 6종(mips 포함) 들어간다(~830KB) | 라이브러리 패키징 | AAB 배포면 무관 |
