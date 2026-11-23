---
name: poc-item
description: CLAUDE.md 8절의 검증 항목(M1~M14) 하나를 계획 → 구현 → 양 플랫폼 검증 → 결과 기록까지 진행한다. "M3 진행해줘", "검증 항목 시작" 등의 요청 시 사용한다.
argument-hint: 검증 항목 ID (예: M3)
allowed-tools:
  - Read
  - Write
  - Edit
  - AskUserQuestion
  - Skill(swift-review)
  - Bash(mkdir -p *)
  - Bash(skip *)
  - Bash(xcodebuild *)
  - Bash(xcrun simctl *)
  - Bash(adb *)
---

# poc-item

$ARGUMENTS 검증 항목을 진행한다. 기록 파일은 `docs/poc/$ARGUMENTS.md`이다.
현재 상태를 감지해 다음 단계를 자동으로 실행한다.

## 상태 감지

| 상태 | 실행 |
|------|------|
| `docs/poc/$ARGUMENTS.md` 없음 | Step 1 (계획) |
| 파일 있음, 상태 ⬜ 또는 🟡 | Step 2 (구현·검증) |
| 상태 ✅ / ⚠️ / ❌ | 결과를 요약해 보여주고, 재검증할지 AskUserQuestion으로 묻는다 |

---

## Step 1. 계획

1. `CLAUDE.md` 8절에서 $ARGUMENTS 항목을 찾는다. 없으면 중단하고 `❌ $ARGUMENTS 항목이 CLAUDE.md 8절에 없습니다.`를 출력한다.
2. `CLAUDE.md` 11절(확정된 패턴)과 선행 항목의 `docs/poc/*.md`를 읽어 이미 확인된 사실을 파악한다.
3. 필요한 SDK API는 공식 문서나 SDK 헤더/소스에서 직접 확인한다. 메서드 시그니처를 추측하지 않는다.
4. `.claude/skills/poc-item/template.md`를 복사해 `docs/poc/$ARGUMENTS.md`를 만들고 아래를 채운다.
   - 검증 질문, iOS·Android 성공 기준
   - 플랫폼별 접근 방식 (Android는 CLAUDE.md 5절 A/B/C안 중 무엇을 쓸지)
   - 변경할 파일 목록
5. 방식 선택지가 여러 개면 AskUserQuestion으로 정하고, 계획 내용을 보여준 뒤 진행 여부를 AskUserQuestion으로 묻는다.
6. 승인되면 상태를 🟡로 바꾸고 Step 2로 간다.

---

## Step 2. 구현·검증

서브에이전트를 쓰지 않고 직접 구현한다.

1. **공통 → iOS → Android 순서**로 구현한다.
2. 각 단계 후 빌드로 확인한다. 실패하면 2회까지 수정을 시도한다.
   - 공통 코드 + iOS: `xcodebuild … SKIP_ACTION=none build`
     (`swift build`는 NMapsMap에 macOS 슬라이스가 없어 실패하므로 쓰지 않는다 — CLAUDE.md 11절 [M1])
   - Android: `xcodebuild … SKIP_ACTION=build build` (트랜스파일 + Gradle까지 실행)
3. 2회 수정해도 빌드가 실패하면 멈춘다. 원인을 **Skip 한계 / SDK 한계 / 설정 문제** 중 하나로 분류해 기록 파일의 "걸림돌" 칸에 남기고 사용자에게 보고한다.
4. 실행 확인: 시뮬레이터·에뮬레이터에서 동작을 확인한다. `skip app launch`는 아티팩트 경로 중복 문제로 실패하므로 쓰지 않는다(CLAUDE.md 11절 [M1]).
   - Android: `xcodebuild … SKIP_ACTION=launch build`(설치·실행). 재실행만 할 때는 `adb shell am start -n com.yslee.swiftuipocskip/swift.uipo.cskip.MainActivity`
   - iOS: `xcrun simctl install booted <DerivedData>/…/Debug-iphonesimulator/SwiftUIPoCSkip.app` 후 `xcrun simctl launch booted com.yslee.swiftuipocskip`
     (화면 상태는 `@AppStorage` 키를 실행 인자로 지정. 예: `-tab camera`)
   - 화면을 직접 확인할 수 없으면 사용자에게 확인을 요청하고, 무엇을 봐야 하는지(성공 기준)를 함께 알려준다.
   - 한쪽 플랫폼만 확인했다면 기록에 명시한다.
5. 구현이 끝나면 `swift-review` 스킬로 변경 파일을 리뷰한다.
   - 🔴 CRITICAL이 있으면 수정하고 다시 리뷰한다. 2회 수정 후에도 남아 있으면 사용자에게 보고하고 기다린다.

---

## Step 3. 결과 기록

1. `docs/poc/$ARGUMENTS.md`의 결과·걸림돌·비용 칸을 채우고 상태를 확정한다.
   - ✅ 성공 / ⚠️ 우회로 성공 / ❌ 불가
   - 우회책을 썼다면 무엇을 왜 우회했는지, 프로덕션에서 감당할 수 있는 수준인지 적는다.
2. `docs/poc-findings.md`의 상태 표에서 $ARGUMENTS 행을 갱신한다. 파일이 없으면 CLAUDE.md 8절 표를 바탕으로 만든다.
3. 다른 항목에도 재사용할 패턴이 확정되었으면 CLAUDE.md 11절에 한 줄로 추가한다.
4. 아래 형식으로 보고한다.

```
## $ARGUMENTS 결과: {상태}
- iOS: {결과 한 줄}
- Android: {결과 한 줄}
- 걸림돌/우회책: {있으면}
- 수정한 파일: {목록}
- 다음 추천 항목: {ID}
```

---

## ✅ 검토 체크리스트

- [ ] iOS와 Android 빌드를 모두 실행했는지 (안 했다면 기록에 명시)
- [ ] 성공 기준을 실제 실행으로 확인했는지
- [ ] 걸림돌의 원인을 분류했는지
- [ ] `docs/poc/$ARGUMENTS.md`, `docs/poc-findings.md`를 갱신했는지
- [ ] 시크릿이 코드나 기록에 들어가지 않았는지
