# SwiftUIPoCSkip — Skip 실사용 PoC (네이버 지도 · 로컬 DB)

> **검증 질문**: [Skip](https://skip.dev)(Lite, transpiled 모드)으로 작성한 SwiftUI 앱에서 아래 두 가지를 **실사용 수준으로** 할 수 있는가? 그렇다면 비용(플랫폼별 코드량, 우회책, 리스크)은 얼마인가?
>
> 1. **1단계 (완료)**: 네이버 지도 SDK를 iOS(NMapsMap)와 Android(map-sdk)에 붙일 수 있는가? — M1~M14
> 2. **2단계 (완료)**: 본 프로젝트에서 쓸 로컬 DB를 양 플랫폼에서 쓸 수 있는가? — D1~D4

## 결론

| 단계 | 상태 |
|---|---|
| 1단계 네이버 지도 (M1~M14) | **된다** (아래) |
| 2단계 로컬 DB (D1~D4) | **된다** (아래) |

### 1단계: 네이버 지도

**된다.** 14개 검증 항목 중 ✅ 성공 9 · ⚠️ 우회로 성공 5 · ❌ 불가 0.

- 지도 표시, 카메라 양방향, 마커·정보창·오버레이, 현위치, 지도 모양, SwiftUI 조합, 생명주기, 대량 마커·클러스터링, Release(R8)까지 막힌 항목이 없다
- 우회한 5개 항목은 모두 코드 안에서 해결했고, 무엇을 왜 우회했는지 기록했다
- Android 지도 래퍼는 **transpiled Swift(A안)로 충분**하다. Kotlin 직접 작성(B안)은 국소적으로만 필요하고, 비공식 Compose 래퍼(C안)는 채택하지 않는다(M14)

<img alt="같은 시나리오 종료 화면: iOS, Android A, B, C" src="docs/images/abc-compare.jpg" width="100%" />

*같은 자동 시나리오를 돌린 뒤의 화면. 왼쪽부터 iOS(`NaverMapView`), Android A안(transpiled Swift), B안(Kotlin), C안(naver-map-compose).*

### 2단계: 로컬 DB

**된다.** 4개 검증 항목 모두 ✅ 성공. [SkipSQL](https://github.com/skiptools/skip-sql) 0.16.1(시스템 SQLite)을 채택했다.

- CRUD·`SQLCodable` 매핑·트랜잭션·마이그레이션(D1), actor 저장소 + 변경 훅 + `@Observable` 상태로 쓰기 후 화면 갱신·재시작 후 유지(D2), DB 장소 ↔ 지도 마커 표시·편집·삭제(D3)가 **플랫폼별 코드 0줄**로 양쪽에서 동작한다
- 장소 1만 개(Release): `fetchAll` iOS 15ms / Android 90ms, 일괄 insert 0.1s / 0.6s, 마커 변환 17ms 이하. Android R8 Release에서도 규칙 추가 없이 동작한다(D4)
- 본 프로젝트 요구사항(암호화·전문 검색 불필요, 데이터 1만 개 이하, 서버 동기화 없음)에 따라 SkipSQL(시스템 SQLite)로 확정했다. SkipSQLPlus는 쓰지 않으므로 추가 검증 항목은 없다. 단, minSdk 28 기기의 오래된 SQLite를 고려해 SQL은 UPSERT·RETURNING·JSON 없이 쓴다. SwiftData·CoreData는 Skip 문서에 지원 언급이 없어 제외했다(미검증)

## 검증 결과

| ID | 항목 | 상태 | 요약 |
|---|---|---|---|
| [M1](docs/poc/M1.md) | SDK 설치·빌드 + 인증 | ✅ | iOS SPM / Android Gradle 설치·인증·타일 표시. macOS 호스트 빌드(`swift build`/`skip test`)는 SDK 매니페스트 문제로 불가 |
| [M2](docs/poc/M2.md) | SwiftUI 화면 안에 지도 표시 | ⚠️ | 전체 화면 + 로고 마진·콘텐츠 패딩 자동 적용. Skip의 safe area 의미 차이를 우회 |
| [M3](docs/poc/M3.md) | Swift 상태 → 지도 카메라 | ✅ | `@Observable` 상태 + 토큰 명령. 7개 명령의 완료 좌표·줌이 양쪽에서 일치 |
| [M4](docs/poc/M4.md) | 지도 → Swift 카메라 이벤트 | ⚠️ | ready/changing/idle 이벤트 일치. Android 리사이즈 시 idle 누락을 합성으로 우회 |
| [M5](docs/poc/M5.md) | 마커 추가/삭제/갱신, 탭 → sheet | ✅ | 공통 id 기준 diff. 8단계 로그 양쪽 일치 |
| [M6](docs/poc/M6.md) | 정보창, 커스텀 마커 이미지 | ⚠️ | 정확한 색 마커, 공통 에셋 공유. Android는 Skip 에셋 경로에 의존 |
| [M7](docs/poc/M7.md) | 폴리라인/폴리곤/원/경로선 | ✅ | 15단계 로그 양쪽 글자 단위 동일 |
| [M8](docs/poc/M8.md) | 현위치 + 권한 요청 | ✅ | 권한 미결정 → 요청 → 허용/거부 흐름 양쪽 동일 |
| [M9](docs/poc/M9.md) | 지도 유형·야간 모드·UI 컨트롤 | ✅ | 시스템 다크 모드 전환이 실행 중 즉시 반영 |
| [M10](docs/poc/M10.md) | ZStack·NavigationStack·TabView·sheet·스크롤 | ⚠️ | Android 터치 충돌(스크롤·sheet가 지도 드래그를 가져감)을 우회 |
| [M11](docs/poc/M11.md) | 생명주기·메모리 누수 | ✅ | 백그라운드 복귀 정상, 생성/해제 반복에서 누수 없음 |
| [M12](docs/poc/M12.md) | 마커 1,000개 이상, 클러스터링 | ⚠️ | 5,000개 적용 iOS 24~36ms / Android 59~101ms. Skip 컬렉션 함정 수정으로 17배 개선 |
| [M13](docs/poc/M13.md) | Release(R8), 앱 크기, 빌드 시간 | ✅ | 코드·규칙 변경 없이 Release 동작. 크기 증가는 네이티브 `.so`가 대부분 |
| [M14](docs/poc/M14.md) | 개발 경험, A/B/C안 비교 | ✅ | 화면 코드 99% 공통. A안 유지 |
| [D1](docs/poc/D1.md) | SkipSQL 설치·CRUD·트랜잭션·마이그레이션 | ✅ | 양쪽 12/12 통과(커밋/롤백, v1 → v2, 다운그레이드 차단). SQLite iOS 3.51.0 / Android API 34 3.39.2 |
| [D2](docs/poc/D2.md) | DB → SwiftUI 상태 갱신 | ✅ | actor 저장소 + `onUpdate` 훅 → 버전 알림 → `@Observable` 재조회. 반영 20~70ms, 재시작 후 유지 |
| [D3](docs/poc/D3.md) | 지도 연동(DB 장소 ↔ 마커) | ✅ | 실제 마커 탭 → 편집·삭제, 지도 탭 → 추가가 DB → 훅 → 마커 diff로 반영(20~56ms). 새 플랫폼 코드 0줄 |
| [D4](docs/poc/D4.md) | 성능·동시성·앱 크기·Release | ✅ | 1만 개 규모 충분, 동시 쓰기·읽기 오류 0(actor 직렬화). 크기 iOS +1.0MB / APK 전송 +0.5MB. R8 통과 |

전체 상태 표와 걸림돌 목록은 [`docs/poc-findings.md`](docs/poc-findings.md)에 있다.

<img alt="마커 5,000개: iOS 개별·클러스터, Android 개별·클러스터·leaf" src="docs/images/markers-clustering.jpg" width="100%" />

*마커 5,000개(M12). 왼쪽부터 iOS 개별, iOS 클러스터, Android 개별, Android 클러스터, Android 줌 18 leaf 마커.*

## 비용

| 구분 | 값 |
|---|---|
| 지도 래퍼 코드 | 공통 638 · iOS 898 · Android 1,147줄 (23% / 33% / 42%). SDK 호출부는 공유되지 않는다 |
| 화면 코드 | 데모 11개 화면 1,699줄 중 **99% 공통** |
| 앱 크기 증가 | iOS `.app` +14.3MB(NMapsMap 13MB). Android 유니버설 APK +97.8MB(ABI 4종 `.so`), arm64만 +27MB → AAB(ABI 분할) 배포 전제 |
| 빌드 시간 | 공통 코드 수정 후 iOS만 12초, iOS + Android 27초(M3 Pro) |
| DB 계층 코드 (2단계) | `PlaceDatabase` + `PlaceRepository` + `PlaceListState` 약 570줄, **전부 공통**(iOS 0 · Android 0) |
| DB 앱 크기 증가 (2단계) | iOS `.app` +1.0MB, Android APK 전송 추정 +0.5MB. SQLite는 양쪽 모두 OS 것을 쓴다(Android는 JNA `libjnidispatch.so` 추가) |

## 리스크

- **Skip 함정 대부분이 런타임에만 드러난다.** M1~M13의 Skip 문제 14건 중 10건은 컴파일을 통과했다. 초기화 순서 NPE, 컬렉션 성능, safe area·터치 의미 차이 등이다. 양 플랫폼에서 같은 시나리오를 돌려 로그를 비교하는 검증이 필요하다
- **`#if SKIP` 코드는 Swift 컴파일러가 검사하지 않는다.** iOS 빌드가 통과해도 Android 컴파일은 실패할 수 있다
- **Skip 내부 규칙 의존**: 에셋 복사 경로(M6), 앱 셸이 Activity 콜백을 넘기지 않는 구조(M8·M9·M11)
- **패리티 테스트(`skip test`) 불가**: NMapsMap에 macOS 슬라이스가 없다
- **map-sdk R8 경고 612건**: 지금은 영향이 없지만, AGP/R8을 올릴 때 Release 실행을 다시 확인해야 한다
- **Skip 동시성 의미 차이(D2·D4)**: `[weak self]`는 무시된다(구독을 명시 해제해야 한다). View의 `async` 메서드는 Android에서만 백그라운드 스레드에서 돈다(`@MainActor`를 명시해야 한다). 기존 D2·D3·M 데모에는 아직 `@MainActor`를 붙이지 않았다
- **DB 쓰기 비용**: 행마다 커밋하면 Android 행당 약 1.4ms다. 쓰기는 트랜잭션으로 묶는다. Android 일괄 insert는 iOS의 약 6배 느리다(JNA 경유로 추정, 미검증)
- **실기기 미측정**: 모든 수치는 시뮬레이터·에뮬레이터 값이다

<img alt="Release 빌드 실행: iOS 카메라·성능, Android 지도·오버레이·현위치·클러스터" src="docs/images/release-run.jpg" width="100%" />

*Release 빌드 실행(M13). 왼쪽 두 장은 iOS, 나머지 네 장은 Android(R8 적용).*

## 아키텍처

```
NaverMapView (SwiftUI, 공통 진입점)  ←→  NaverMapState (@Observable, 공통 상태)
 ├─ iOS      #if !SKIP  → UIViewRepresentable + NMFNaverMapView           (NaverMapView+iOS.swift)
 └─ Android  #if SKIP   → ComposeView { AndroidView(MapView) } — A안       (NaverMapView+Android.swift)
```

- 공통 레이어에는 순수 Swift 모델(`MapCamera`, `MapMarker`, `MapOverlay`, `MapAppearance` …)과 id 기준 diff만 둔다. SDK 타입은 플랫폼 파일 밖으로 내보내지 않는다
- 카메라·현위치 명령은 id 붙은 토큰으로 보내고, 플랫폼은 마지막으로 적용한 id와 다를 때만 적용한다
- 지도 → Swift 이벤트는 공통 enum(`MapCameraEvent`, `MapLocationEvent`)으로 올린다

```
PlaceListState (@MainActor @Observable)  ──fetchAll──▶  PlaceRepository (actor, 단일 연결)
       ▲                                                   │ write → SkipSQL onUpdate 훅 → 버전 +1
       └──────────── 변경 알림(version) ◀──────────────────┘
PlaceDatabase (SkipSQL SQLContext, 마이그레이션·CRUD) — SQL 타입은 이 파일 밖으로 내보내지 않는다
```

- DB 쓰기는 상태 → 저장소로만 하고, 화면(목록·지도 마커)은 훅 → 재조회로만 바뀐다. 재조회가 겹치면 더 큰 버전의 스냅샷만 반영한다

## 실행 방법

### 환경

| 항목 | 버전 |
|---|---|
| Skip | 1.9.21 (Homebrew), skip-ui 1.66.x, transpiled 모드 |
| Xcode / Swift | 26.3 / 6.2, iOS 17.0+ |
| Android | minSdk 28, compileSdk 37, Kotlin 2.3.0, AGP 9.2.0 |
| 네이버 지도 SDK | iOS NMapsMap 3.24.1 (SPM) / Android map-sdk 3.24.1 (Maven) |
| 로컬 DB | SkipSQL 0.16.1 (SPM, Gradle 의존성은 Skip이 자동 추가) |

### 1. 인증 키 준비

1. [네이버 클라우드 콘솔](https://console.ncloud.com)의 Maps Application에서 Client ID(NCP Key ID)를 발급받는다
2. 콘솔에 iOS Bundle ID와 Android 패키지명 `com.yslee.swiftuipocskip`을 모두 등록한다
3. 템플릿을 복사해 키를 채운다. `Secrets.swift`는 `.gitignore` 대상이다

```bash
cp docs/Secrets.swift.template Sources/SwiftUIPoCSkip/Secrets.swift
```

### 2. 빌드·실행

`skip app launch`와 `swift build`/`skip test`는 이 저장소에서 동작하지 않는다(M1). 대신 `xcodebuild`의 `SKIP_ACTION`으로 Android 단계를 제어한다.

```bash
# iOS만 빌드
xcodebuild -workspace Project.xcworkspace -scheme "SwiftUIPoCSkip App" \
  -destination 'platform=iOS Simulator,name=iPhone 17' SKIP_ACTION=none build

# iOS + Android(Gradle) 빌드 — Android 코드를 건드렸다면 반드시 통과시킨다
xcodebuild -workspace Project.xcworkspace -scheme "SwiftUIPoCSkip App" \
  -destination 'platform=iOS Simulator,name=iPhone 17' SKIP_ACTION=build build

# Android 설치·실행(에뮬레이터가 켜져 있어야 한다)
xcodebuild -workspace Project.xcworkspace -scheme "SwiftUIPoCSkip App" \
  -destination 'platform=iOS Simulator,name=iPhone 17' SKIP_ACTION=launch build

# iOS 설치·실행
xcrun simctl install booted <DerivedData>/Build/Products/Debug-iphonesimulator/SwiftUIPoCSkip.app
xcrun simctl launch booted com.yslee.swiftuipocskip

# Release APK(R8)
xcodebuild -workspace Project.xcworkspace -scheme "SwiftUIPoCSkip App" -configuration Release \
  -destination 'platform=iOS Simulator,name=iPhone 17' SKIP_ACTION=assemble build
```

- `Darwin/SwiftUIPoCSkip.xcconfig`의 기본값은 `SKIP_ACTION = launch`다. Xcode에서 실행할 때 에뮬레이터가 꺼져 있으면 Android 단계가 실패한다
- 앱은 탭 5개(Map / Camera / Marker / Overlay / Lab)로 되어 있다. Lab에는 현위치, 지도 모양, SwiftUI 조합, 생명주기, 성능, A/B/C 비교, 로컬 DB(D1~D4) 데모가 있다
- iOS는 실행 인자로 화면을 지정할 수 있다. 예: `xcrun simctl launch booted com.yslee.swiftuipocskip -tab lab -labRoute abc -abcAutorun YES`. DB 데모 경로는 `database`(D1) · `places`(D2) · `placeMap`(D3) · `dbPerf`(D4)이고, 자동 실행 키는 `-<경로>Autorun YES`다

### 3. 로그

```bash
adb logcat | grep -iE "swiftuipocskip|naver|AndroidRuntime"
xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "com.yslee.swiftuipocskip"'
```

## 저장소 구조

```
Package.swift                 # SPM 매니페스트(NMapsMap은 iOS 조건부 의존성)
Skip.env                      # 앱 이름·번들 ID·버전(iOS/Android 공유)
Sources/SwiftUIPoCSkip/
  NaverMapView.swift          # 공통 진입점
  NaverMapView+iOS.swift      # iOS 구현(#if !SKIP)
  NaverMapView+Android.swift  # Android 구현(#if SKIP, A안)
  NaverMapState.swift, Map*.swift   # 공통 상태·모델·diff
  Place*.swift                # 로컬 DB: 모델·SkipSQL 계층·actor 저장소·목록 상태
  *DemoView.swift             # 항목별 데모 화면
  Skip/skip.yml               # Android Gradle 의존성·Maven 저장소
  Skip/*.kt                   # 직접 작성한 Kotlin(M14 B안 비교용)
Darwin/                       # iOS 앱 셸
Android/                      # Android 앱 셸
docs/
  poc-findings.md             # 전체 상태 표, 걸림돌 목록
  poc/M1.md … M14.md, D1.md … D4.md  # 항목별 계획·결과·걸림돌·비용
  naver-map-ios-notes.md      # iOS 연동 패턴 노트
```

## 범위 밖

UI 디자인 완성도, 서버 연동(DB 서버 동기화 포함), 검색·지오코딩 REST API, 스토어 배포, 실기기 측정, Skip Fuse(native) 모드.
