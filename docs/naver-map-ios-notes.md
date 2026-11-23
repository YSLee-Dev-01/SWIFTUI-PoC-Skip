# 네이버 지도 iOS 연동 노트 (TabiKori에서 가져옴)

출처: TabiKori `DesignSystem/Sources/Map/` 실제 구현 (`TabiMapView`, `TabiMapView+Coordinator`, `TabiClusteringKey`, `TabiMapMarkerImageFactory`) + `.claude/specs/features/naver_map/`
SDK: NMapsMap 3.23.3 (TabiKori 기준), Swift 6, `UIViewRepresentable`

> **iOS 쪽은 TabiKori 앱에서 실제로 동작한 패턴이다.**
> **Android 대응 API는 전부 (미검증)이다.** 해당 검증 항목을 진행할 때 공식 문서로 확인한 뒤 이 문서를 갱신한다.

---

## 1. 구조

```
TabiMapView: UIViewRepresentable         ← 값만 받는 struct (좌표·마커·옵션·콜백·토큰)
 ├─ makeUIView    → NMFNaverMapView 생성, 델리게이트 연결, 초기 카메라 1회, sync()
 ├─ updateUIView  → UI 옵션 반영 + sync()  (카메라는 건드리지 않음)
 └─ Coordinator (NSObject)
     ├─ NMFMapViewTouchDelegate / NMFMapViewCameraDelegate
     ├─ markerCache: [String: NMFMarker]   ← id 기준 diff
     ├─ clusterer: NMCClusterer<Key>?
     └─ lastApplied{Fit,Focus}Token        ← 1회성 카메라 명령 처리
```

- 공개 API에는 SDK 타입을 노출하지 않는다. 좌표는 `Double` 위경도, 마커는 자체 모델(`id`, 위경도, 제목, 아이콘, 색, index, isHighlighted)을 쓴다.
- 이 PoC의 `NaverMapView` / `NaverMapState` 설계에 그대로 적용한다 (CLAUDE.md 5절).

## 2. 확정된 패턴 (iOS)

| # | 패턴 | 상세 | 관련 항목 |
|---|---|---|---|
| P1 | **델리게이트는 `NMFNaverMapView.mapView`에 단다** | `naverMapView.mapView.touchDelegate = coordinator`, `naverMapView.mapView.addCameraDelegate(delegate: coordinator)`. `NMFNaverMapView.delegate`와 `.positionMode`는 deprecated다. | M2, M4 |
| P2 | **초기 카메라는 `makeUIView`에서 1회만** | `NMFCameraUpdate(scrollTo: NMGLatLng(...), zoomTo:)` → `moveCamera`. `updateUIView`에서 카메라를 설정하면 리렌더링 때마다 사용자가 움직인 지도가 원위치로 돌아간다. | M3 |
| P3 | **SwiftUI → 지도 1회성 명령은 "토큰"으로** | `boundsFitToken: Int`, `focusToken: Int`(+ 좌표)를 넘긴다. Coordinator가 `lastAppliedToken`과 비교해 **값이 바뀔 때만** 카메라를 이동한다. 상태 기반 SwiftUI에서 명령형 카메라 이동을 표현하는 방법이다. | M3 |
| P4 | **마커는 id 기준 diff** | 새 id 집합과 캐시 키를 비교해 삭제분은 `marker.mapView = nil` 후 캐시에서 제거하고, 신규만 생성한다. 기존 마커는 크기 등 가벼운 속성만 갱신하고, 아이콘은 외형(icon/color/index)이 바뀐 경우에만 다시 만든다. | M5, M12 |
| P5 | **마커 탭이 지도 탭으로 넘어가지 않게** | `marker.touchHandler = { [weak self] _ in self?.onMarkerTapped(id); return true }`. `true`를 반환하면 이벤트를 소비한다. | M5 |
| P6 | **사용자 제스처로 인한 카메라 변경만 구분** | `cameraWillChangeByReason`에서 `reason == NMFMapChangedByGesture`일 때만 `onMapDragged()`를 호출한다. | M4 |
| P7 | **카메라 이동 완료 = `mapViewCameraIdle`** | `mapView.cameraPosition.target`(중심)과 `target.distance(to: mapView.contentBounds.northEast)`(보이는 반경, m)를 콜백으로 올린다. | M4 |
| P8 | **커스텀 마커 이미지 = SwiftUI 뷰 렌더링 + 캐시** | `ImageRenderer(content: PinView(...))`, `scale = UIScreen.main.scale`, 결과를 `NMFOverlayImage(image:reuseIdentifier:)`로 만든다. `reuseIdentifier`(예: `"icon-color-index"`)로 딕셔너리에 캐시한다. 팩토리는 `@MainActor`이다. | M6 |
| P9 | **폴리라인 기본값은 점선** | `NMFPolylineOverlay`의 `pattern` 기본값은 `[2, 1]`(점선)이다. 실선은 `overlay.pattern = []`로 설정한다. 생성자 `NMFPolylineOverlay(coords)`는 Optional을 반환한다. | M7 |
| P10 | **현위치 모드** | `mapView.positionMode = .direction`(추적) / `.normal` / `.disabled`, `naverMapView.showLocationButton`. 권한이 거부되면 SDK가 에러 없이 조용히 무시한다. | M8 |
| P11 | **UI 컨트롤·여백** | `showZoomControls`. 하단 시트에 가려지는 영역은 `mapView.contentInset = UIEdgeInsets(bottom:)`으로 처리한다(카메라 중심 보정). | M9, M10 |
| P12 | **fit 계산 전 프레임 안정화 대기** | `makeUIView` 시점에는 bounds가 `.zero`이거나, SwiftUI의 중간 레이아웃 값일 수 있다. 그래서 **연속 두 런루프에서 bounds가 같을 때만** `NMFCameraUpdate(fit: NMGLatLngBounds(latLngs:), padding:)`을 적용하고, 그 전에는 `DispatchQueue.main.async`로 최대 40회 재시도한다. 10회는 0.5초 전환 애니메이션을 다 덮지 못해 fit이 가끔 누락되었다. | M3, M10 |
| P13 | **클러스터링 = 번들된 `NMC*`** | 별도 의존성 없이 쓴다. 키 타입은 `NSObject` + `NMCClusteringKey` + `NSCopying`이고, `isEqual`/`hash`는 id 기준으로 재정의한다. `NMCBuilder<Key>()` → `build()` → `clusterer.mapView = mapView` → `addAll([Key: NSObject])` / `removeAll([Key])`로 다룬다. 클러스터링 모드와 일반 마커 모드는 동시에 쓰지 않는다(전환 시 반대쪽 `clear`). | M12 |
| P14 | **클러스터 leaf 마커 탭** | `builder.leafMarkerUpdater`에 커스텀 `NMCLeafMarkerUpdater`를 넣는다. 그 안에서 `NMCDefaultLeafMarkerUpdater().updateLeafMarker(info, marker)`를 먼저 호출하고, `info.tag`로 id를 꺼내 캡션·아이콘·`touchHandler`를 설정한다. | M12 |

## 3. Swift 6 동시성 처리

- `@preconcurrency import NMapsMap` — SDK가 Sendable 표기를 하지 않아 생기는 경고·에러를 억제한다.
- Coordinator는 `@unchecked Sendable`이다. `makeUIView`/`updateUIView`와 SDK 델리게이트가 모두 메인 스레드에서만 호출된다는 전제이며, `DispatchQueue.main.async`로 `self`를 넘기기 위해 필요했다.
- `NMFMapView`의 `bounds` 접근과 `moveCamera`, `NMFMarker.iconImage` 설정은 `@MainActor`로 격리되어 있다. 메인 액터임이 보장된 경로에서는 `MainActor.assumeIsolated { ... }`로 감싼다.
- Skip Lite에서 이 iOS 코드는 `#if !SKIP` 안에만 있으므로 그대로 쓸 수 있다.

## 4. 함정

| 증상 | 원인 / 해결 |
|---|---|
| 리렌더링 때마다 지도가 초기 위치로 튐 | `updateUIView`에서 카메라 설정 → P2 |
| 같은 id 마커가 1개만 남음 | 캐시가 딕셔너리라 중복 id는 마지막 항목만 남는다. 호출부에서 id를 고유하게 보장해야 한다. |
| 같은 id 마커의 좌표 변경이 반영 안 됨 | diff가 id만 보기 때문이다. 좌표가 바뀌는 경우는 별도 처리하거나 `.id(_:)`로 뷰를 다시 만든다. |
| 폴리라인이 점선으로 보임 | P9 |
| bounds fit이 가끔 일부 마커만 보이게 됨 | 레이아웃이 확정되기 전에 fit을 계산해서다 → P12 |
| 지도가 빈 화면 | 인증 키 문제. TabiKori는 **Gov 키**(`NMFGovClientId`, xcconfig → Info.plist)를 썼다. 이 PoC에서 일반 NCP 키를 쓰면 `NMFNcpKeyId` / `NMFNcpKeyClient`를 써야 한다. |

## 5. Android 대응 API 후보 (전부 미검증)

검증 항목을 진행할 때 공식 문서(navermaps.github.io/android-map-sdk)로 확인하고, 확인되면 "(미검증)"을 지운다.

| iOS 패턴 | Android 후보 |
|---|---|
| P1 델리게이트 | `MapView.getMapAsync { naverMap -> }`로 `NaverMap`을 받아 리스너 등록 (미검증) |
| P2 초기 카메라 | `NaverMapOptions.camera(...)` 또는 `getMapAsync` 최초 1회 `moveCamera` (미검증) |
| P5 마커 탭 소비 | `Marker.onClickListener = Overlay.OnClickListener { true }` (미검증) |
| P6 제스처 구분 | `addOnCameraChangeListener { reason, animated -> }` + `CameraUpdate.REASON_GESTURE` (미검증) |
| P7 카메라 idle | `addOnCameraIdleListener`, `naverMap.cameraPosition.target`, `contentBounds` (미검증) |
| P8 마커 이미지 | `OverlayImage.fromBitmap` / `fromView` — SwiftUI 뷰를 렌더링해 공유할 수 있는지가 M6의 핵심 질문 (미검증) |
| P9 폴리라인 | `PolylineOverlay`, 기본 패턴 확인 필요 (미검증) |
| P10 현위치 | `FusedLocationSource` + `naverMap.locationTrackingMode` (미검증) |
| P12 프레임 대기 | Compose `AndroidView`에서도 같은 문제가 생기는지 확인 필요 (미검증) |
| P13·P14 클러스터링 | `com.naver.maps.map.clustering.Clusterer`, `ClusteringKey`, `LeafMarkerUpdater` (미검증) |
