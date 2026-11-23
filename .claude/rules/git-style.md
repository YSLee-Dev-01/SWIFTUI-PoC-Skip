---
name: git-style
description: Git 커밋 컨벤션. 커밋 메시지 작성 시 항상 이 규칙을 따른다.
---

## 커밋 메시지 형식

```
<type>(변경된 부분 > 상세): 제목 (CC)
```

예: `Feat(Map > Android): MapView 생명주기 전달 추가 (CC)`

---

## Type

| type | 사용 상황 |
|------|---------|
| `Feat` | 새로운 기능·검증 코드 추가 |
| `Fix` | 버그 수정 |
| `Refactor` | 동일한 기능을 더 나은 코드로 변경 |
| `Style` | 기능 변경 없이 코드 스타일만 변경 |
| `Design` | UI 디자인만 수정 |
| `Test` | 테스트 코드 추가/수정 |
| `Build` | Package.swift, skip.yml, Gradle, xcconfig 등 빌드 설정 변경 |
| `Docs` | PoC 결과 기록(`docs/`), README 등 문서 변경 |
| `Chore` | 폴더 정리 등 기타 작업 |
| `AI` | Claude Code 설정/스킬/규칙 문서 변경 (scope 생략, `AI: 제목` 형식) |

---

## 변경된 부분

| 변경된 부분 | 사용 상황 |
|------------|---------|
| `Map` | 지도 래퍼(`NaverMapView`)와 지도 상태·모델 |
| `Demo` | 지도 데모 화면, 템플릿 화면 정리 |
| `iOS` | iOS 전용 코드·설정 (`#if !SKIP`, Darwin/) |
| `Android` | Android 전용 코드·설정 (`#if SKIP`, `Skip/*.kt`, Android/) |
| `Skip` | skip.yml, Skip.env 등 Skip 설정 |
| `App` | 앱 진입점, AppDelegate, 앱 전반 |
| `PoC` | `docs/poc/` 검증 기록 |

- 상세에는 검증 항목 ID를 써도 된다. 예: `Docs(PoC > M3): 카메라 제어 결과 기록 (CC)`

---

## 제목 작성 규칙

- 한국어로 작성
- 명사형 또는 동사형으로 마무리 (예: "예외처리 추가", "색상 값 수정")
- 50자 이내
- 마침표 없음
- 가장 마지막에는 `(CC)` 키워드 추가
- `Co-Authored-By` 같은 트레일러는 적지 않음
