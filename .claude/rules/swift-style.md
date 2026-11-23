---
name: swift-style
description: Swift 코딩 컨벤션 (Skip Lite 트랜스파일 환경 기준)
paths:
  - "Sources/**/*.swift"
  - "Tests/**/*.swift"
---

> 이 코드는 iOS에서 그대로 컴파일되고, Android에서는 Kotlin으로 트랜스파일된다.
> 일반 Swift 컨벤션보다 **"양쪽에서 모두 빌드된다"**가 우선이다.

## 1. 네이밍

### 파일 / 타입명

| 항목 | 규칙 | 예시 |
|------|------|------|
| SwiftUI View | `{Name}View` | `NaverMapView` |
| 상태 객체 (@Observable) | `{Name}State` / `{Name}ViewModel` | `NaverMapState` |
| 플랫폼 구현 파일 | `{Type}+iOS.swift` / `{Type}+Android.swift` | `NaverMapView+Android.swift` |
| Extension 파일 | `{Type}+.swift` | `MapCoordinate+.swift` |
| 공통 모델 | SDK와 무관한 도메인 이름 | `MapCoordinate`, `MapMarker`, `MapCamera` |
| 직접 작성하는 Kotlin | `{Name}.kt` (`Sources/SwiftUIPoCSkip/Skip/`) | `NaverMapComposable.kt` |

### 함수 / 변수

- camelCase 사용
- 함수명은 동사로 시작: `moveCamera()`, `syncMarkers()`, `makeMarker()`
- Bool 변수는 `is`, `has`, `should` 프리픽스 사용
- 콜백 프로퍼티는 `on{Event}`: `onMapTapped`, `onMarkerTapped`, `onCameraChanged`
- 내부 프로퍼티를 참조할 때는 `self` 키워드 사용

### 프로토콜

- 역할을 나타낼 때: `{Name}Protocol` 접미사
- 능력을 나타낼 때: `-able`, `-ing` 접미사

---

## 2. 포맷

- 정렬 목적의 다중 공백 금지 — 단일 공백만 사용

```swift
// ✅
let seoul = MapCoordinate(latitude: 37.5666, longitude: 126.9784)
let busan = MapCoordinate(latitude: 35.1796, longitude: 129.0756)

// ❌
let seoul = MapCoordinate(latitude: 37.5666, longitude: 126.9784)
let busan  = MapCoordinate(latitude: 35.1796, longitude: 129.0756)
```

---

## 3. 코드 구조

### MARK 섹션 순서

```swift
// MARK: - Properties
// MARK: - Init
// MARK: - Life Cycle(Class) / View (SwiftUI View)
// MARK: - Method
```

### Extension으로 프로토콜 채택 분리

프로토콜 채택은 본문에 포함하지 않고 별도 `extension`으로 분리한다 (iOS 델리게이트 등):

```swift
// MARK: - NMFMapViewTouchDelegate
extension NaverMapCoordinator: NMFMapViewTouchDelegate {
    func mapView(_ mapView: NMFMapView, didTapMap latlng: NMGLatLng, point: CGPoint) { ... }
}
```

### 접근 제어 분리

같은 타입의 `private` 멤버는 하단 `extension`에 모아서 선언한다:

```swift
// MARK: - Method
private extension NaverMapCoordinator {
    func makeMarker(from marker: MapMarker) -> NMFMarker { ... }
}
```

---

## 4. 플랫폼 분기 (Skip)

- 플랫폼 구현은 **파일 단위로 분리**한다. 한 파일 안에서 `#if SKIP` / `#else`가 여러 번 번갈아 나오지 않게 한다.
  - `NaverMapView.swift` — 공통 (분기 없음 또는 최소한의 진입 분기)
  - `NaverMapView+iOS.swift` — 파일 전체를 `#if !SKIP` → `#if canImport(NMapsMap)`로 감쌈
  - `NaverMapView+Android.swift` — 파일 전체를 `#if SKIP`로 감쌈
- 짧은 분기(몇 줄)는 `ContentView.swift`의 `PlatformHeartView`처럼 한 뷰 안에서 처리해도 된다.
- 분기 조건은 `#if SKIP` / `#if !SKIP`으로 통일한다. `#if os(Android)`는 쓰지 않는다.
- SDK 타입(`NMGLatLng`, `NMFMarker`, `LatLng`, `Marker`, `NaverMap`)은 플랫폼 구현 파일 밖으로 내보내지 않는다. 공통 레이어는 공통 모델만 쓴다.
- Kotlin import는 `#if SKIP` 안에 쓰고, 와일드카드는 `import com.naver.maps.map.__` 형식을 쓴다.

---

## 5. Swift 관용구

### guard let vs if let

- 이후 흐름에서 값이 반드시 필요한 경우 → `guard let` (조기 탈출)
- 분기 처리가 필요한 경우 → `if let`

### weak self 캡처

- `class` 타입의 비동기 콜백·SDK 핸들러 클로저(`touchHandler`, 카메라 리스너 등)에서 `self` 참조 시 `[weak self]` 캡처, `guard let self`로 사용
- `#if SKIP` 블록 안 클로저는 Kotlin 람다가 된다. `[weak self]`가 트랜스파일 후 의도대로 동작하는지 첫 사용 때 확인하고 결과를 findings에 기록한다

### 타입

- 우변으로 타입이 명확한 경우 타입 생략, 컬렉션 리터럴·함수 반환 타입은 명시
- 숫자: Swift `Int` → Kotlin `Int`(32bit). Java API가 `Float`/`Long`을 받으면 `Float(x)`, `Int64(x)`로 명시 변환

### Optional

- `!` 강제 언래핑 금지 — `guard let` 또는 `??` 사용 (테스트 코드만 예외)
- `#if SKIP` 블록에서 Java API 반환값은 null일 수 있다고 보고 Optional로 다룬다

### Skip이 지원하지 않는 Swift 기능

- 트랜스파일 에러가 나면 메시지에 나온 대로 지원되는 문법으로 바꾼다
- 같은 제약을 두 번 이상 만나면 CLAUDE.md "확정된 패턴"에 한 줄로 추가한다

---

## 6. SwiftUI 뷰 분리 기준

- `body`가 50줄을 넘으면 서브뷰로 분리
- 반복되는 UI 패턴은 별도 View로 추출

---

## 7. 접근 제어

가능한 한 좁게: `private` → `fileprivate` → `internal` → `public`

| 수준 | 사용 기준 |
|------|----------|
| `private` | 같은 타입 선언 내에서만 사용 |
| `fileprivate` | 같은 파일 내 extension에서 접근 필요 시 |
| `internal` (기본값) | 모듈 내 다른 타입에서 접근 필요 시 — 명시 생략 |
| `public` | Darwin/Android 앱 셸에서 참조해야 할 때만 (`SwiftUIPoCSkipRootView` 등) |

---

## 8. 로깅과 에러 처리

- `print` / `debugPrint` 금지. `SwiftUIPoCSkipApp.swift`의 `logger`(OSLog)를 사용한다. Android에서는 logcat으로 출력된다
- SDK 인증 실패, 지도 로드 실패, 권한 거부는 반드시 `logger.error`로 남긴다
- `catch` 블록을 비워두거나 `_ = try?`로 에러를 묵살하지 않는다
