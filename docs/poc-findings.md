# PoC 검증 결과 (네이버 지도 × Skip)

항목별 상세는 `docs/poc/{ID}.md`에 있다.
상태: ⬜ 미착수 / 🟡 진행 중 / ✅ 성공 / ⚠️ 우회로 성공 / ❌ 불가

| ID | 단계 | 항목 | 상태 | 요약 |
|---|---|---|---|---|
| M1 | 기본 | SDK 설치·빌드(iOS SPM / Android Gradle) + 인증 성공 | ✅ | 양 플랫폼 설치·빌드·인증·타일 표시 성공. macOS 호스트 빌드(`swift build`/`skip test`)는 SDK SPM 매니페스트 문제로 실패하며, 범위에서 제외했다 |
| M2 | 기본 | SwiftUI 화면 안에 지도 표시 (크기·safe area·회전) | ⬜ | |
| M3 | 기본 | Swift 상태 → 지도: 카메라 이동/줌/애니메이션 | ⬜ | |
| M4 | 기본 | 지도 → Swift 상태: 카메라 변경 이벤트로 중심 좌표·줌 반영 | ⬜ | |
| M5 | 기본 | 마커 추가/삭제/갱신, 탭 이벤트 → SwiftUI 상태·sheet | ⬜ | |
| M6 | 기본 | 정보창, 커스텀 마커 이미지 (공통 에셋 사용 가능 여부) | ⬜ | |
| M7 | 실사용 | 오버레이: 폴리라인/폴리곤/원/경로선 | ⬜ | |
| M8 | 실사용 | 현위치 표시 + 권한 요청 흐름 (LocationTrackingMode) | ⬜ | |
| M9 | 실사용 | 지도 유형·레이어·야간 모드(다크 모드 연동)·기본 UI 컨트롤 | ⬜ | |
| M10 | 실사용 | SwiftUI 조합: ZStack 오버레이 UI, NavigationStack push/pop, TabView 전환, sheet, 스크롤 제스처 충돌 | ⬜ | |
| M11 | 실사용 | 생명주기: 백그라운드/포그라운드 전환, 화면 이탈 시 해제·메모리 누수 | ⬜ | |
| M12 | 비용 | 성능: 마커 1,000개 이상, 클러스터링 | ⬜ | |
| M13 | 비용 | Release 빌드(R8), 앱 크기 증가량, 빌드 시간 | ⬜ | |
| M14 | 비용 | 개발 경험: 공통 코드와 플랫폼별 코드 비율, Android A/B/C안 비교, 디버깅 난이도 | ⬜ | |

## 안 되는 것 / 걸림돌 목록

| 항목 | 문제 | 분류 | 상태 |
|---|---|---|---|
| M1 | `SPM-NMapsMap` 매니페스트가 macOS 버전을 선언하지 않는다(10.13). 의존하는 `NMapsGeometry`(macOS 11)와 충돌해서 `swift build`/`skip test`가 패키지 그래프 검증에서 실패한다 | SDK 한계 | 범위 제외(macOS 미지원). `skip test`(패리티 테스트)를 쓸 수 없다 |
| M1 | `skip app launch`가 아티팩트 경로를 잘못 계산한다(`…/SWIFTUI-PoC-Skip/SWIFTUI-PoC-Skip/.build/…`) | Skip 도구/설정 (조사 중) | 우회: `xcodebuild SKIP_ACTION=launch` + `simctl` |
| M1 | Android에서 SF Symbol `map.fill`이 ⚠️ 아이콘으로 표시된다 | Skip 한계 | 보류 (M10) |
| M1 | 양 플랫폼의 SDK 기본 카메라 위치가 다르다(iOS 정자동 / Android 서울시청) | SDK 차이 | M3에서 초기 카메라를 명시 |
