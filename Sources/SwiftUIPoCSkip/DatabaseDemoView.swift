import Foundation
import SwiftUI

/// D1 검증 단계 하나의 결과.
struct DatabaseCheck: Identifiable {
    let id: Int
    let title: String
    let isPassed: Bool
    let detail: String
}

/// D1 시나리오에서 롤백을 일부러 일으키는 오류.
struct DatabaseRollbackProbe: Error {}

/// D1 데모: SkipSQL 마이그레이션·CRUD·타입 왕복·트랜잭션·제약 위반을 순서대로 실행하고 결과를 `DB: ✅/❌` 로그로 남긴다.
///
/// - 매번 DB 파일을 지우고 시작하므로 반복 실행해도 결과가 같다(앱 재시작 후 유지는 D2 범위).
/// - main actor에서 동기로 실행한다(actor·화면 갱신 구조는 D2 범위).
/// - iOS 실행 인자 `-tab lab -labRoute database -databaseAutorun YES`로 자동 실행한다.
struct DatabaseDemoView: View {
    // MARK: - Properties
    @State private var checks: [DatabaseCheck] = []
    @State private var summary = "아직 실행하지 않음"
    @State private var hasAutorunOnAppear = false
    @AppStorage("databaseAutorun") private var autorunOnAppear = false

    // MARK: - View
    var body: some View {
        List {
            Section {
                Text(self.summary)
                    .font(.caption)
                Button("D1 검증 실행") {
                    self.runScenario()
                }
            }
            Section("결과") {
                ForEach(self.checks) { check in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((check.isPassed ? "✅ " : "❌ ") + check.title)
                        Text(check.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("로컬 DB (D1)")
        .onAppear {
            if self.autorunOnAppear && !self.hasAutorunOnAppear {
                self.hasAutorunOnAppear = true
                self.runScenario()
            }
        }
    }
}

// MARK: - Method
private extension DatabaseDemoView {
    func runScenario() {
        self.checks = []
        let start = Date()
        logger.info("DB: D1 시나리오 시작")
        do {
            let path = try Self.prepareDatabasePath()
            try self.checkMigration(path: path)
            let db = try PlaceDatabase(path: path)
            defer {
                Self.close(db)
            }
            try self.checkCRUD(db)
            try self.checkTransaction(db)
            self.checkConstraint(db)
        } catch {
            self.record("시나리오 중단", false, "\(error)")
        }
        let failed = self.checks.filter { !$0.isPassed }.count
        let elapsed = Int(Date().timeIntervalSince(start) * 1000.0)
        self.summary = "통과 \(self.checks.count - failed) / 실패 \(failed) · \(elapsed)ms"
        logger.info("DB: D1 시나리오 끝 — \(self.summary)")
    }

    /// 구버전(v1) 앱이 만든 DB에 v2를 적용한다 → 기존 행 유지·컬럼 추가·재적용 no-op·다운그레이드 차단.
    func checkMigration(path: String) throws {
        let v1 = try PlaceDatabase(path: path, migrationCount: 1)
        let v1Columns = try v1.columnNames()
        self.record("열기 + v1 마이그레이션", v1.schemaVersion == Int64(1) && !v1Columns.contains("memo"), "SQLite \(v1.sqliteVersion) · userVersion \(v1.schemaVersion) · 컬럼 \(v1Columns.joined(separator: ","))")
        // 정보 항목이라 통과/실패 집계에 넣지 않는다.
        logger.info("DB: ℹ️ SQLite 기능 — \(v1.probeFeatures().joined(separator: " "))")
        try v1.insertRaw(name: "서울시청", latitude: 37.5666, longitude: 126.9784)
        try v1.insertRaw(name: "부산역", latitude: 35.1152, longitude: 129.0422)
        try v1.close()

        let v2 = try PlaceDatabase(path: path)
        let columns = try v2.columnNames()
        let oldRows = try v2.fetchAll()
        let isMemoEmpty = oldRows.filter { $0.memo != nil }.isEmpty
        self.record("v1 → v2 마이그레이션", v2.schemaVersion == Int64(2) && columns.contains("memo") && oldRows.count == 2 && isMemoEmpty, "userVersion \(v2.schemaVersion) · 컬럼 \(columns.joined(separator: ",")) · 기존 행 \(oldRows.map { $0.name }.joined(separator: ","))")
        try v2.close()

        let reopened = try PlaceDatabase(path: path)
        let reopenedCount = try reopened.count()
        self.record("재적용 no-op", reopened.schemaVersion == Int64(2) && reopenedCount == Int64(2), "userVersion \(reopened.schemaVersion) · 행 \(reopenedCount)")
        try reopened.close()

        var downgradeDetail = "예외 없음"
        var isDowngradeBlocked = false
        do {
            let downgraded = try PlaceDatabase(path: path, migrationCount: 1)
            try downgraded.close()
        } catch {
            isDowngradeBlocked = error is PlaceDatabaseError
            downgradeDetail = "\(error)"
        }
        self.record("다운그레이드 차단", isDowngradeBlocked, downgradeDetail)
    }

    /// `SQLCodable` 매핑 CRUD + 타입 왕복(좌표 Double, 한글, nil, Date).
    func checkCRUD(_ db: PlaceDatabase) throws {
        let createdAt = Date()
        let draft = Place(id: nil, name: "광화문 🏯 테스트", coordinate: MapCoordinate(latitude: 37.575987654321, longitude: 126.976812345678), memo: nil, createdAt: createdAt)
        let inserted = try db.insert(draft)
        self.record("insert (자동 id)", inserted.id != nil, "id \(inserted.id.map { String($0) } ?? "nil")")
        guard let id = inserted.id else {
            return
        }

        guard let fetched = try db.fetch(id: id) else {
            self.record("fetch", false, "id \(id) 없음")
            return
        }
        let dateDiff = abs(fetched.createdAt.timeIntervalSince1970 - createdAt.timeIntervalSince1970)
        let isSame = fetched.name == draft.name && fetched.coordinate == draft.coordinate && fetched.memo == nil
        self.record("fetch + 타입 왕복", isSame && dateDiff < 0.001, "이름 \(fetched.name) · 좌표 \(fetched.coordinate.latitude),\(fetched.coordinate.longitude) · memo nil=\(fetched.memo == nil) · Date 차이 \(dateDiff)s (정확히 같음=\(fetched.createdAt == createdAt))")

        var edited = fetched
        edited.memo = "메모 수정됨"
        edited.name = "광화문"
        let updatedRows = try db.update(edited)
        let reloaded = try db.fetch(id: id)
        self.record("update", updatedRows == 1 && reloaded?.memo == "메모 수정됨" && reloaded?.name == "광화문", "변경 행 \(updatedRows) · memo \(reloaded?.memo ?? "nil")")

        let all = try db.fetchAll()
        let filtered = try db.fetchAll(nameContains: "역")
        self.record("조회 (정렬·조건)", all.count == 3 && filtered.count == 1, "전체 \(all.map { $0.name }.joined(separator: ",")) · '역' 포함 \(filtered.map { $0.name }.joined(separator: ","))")

        let deletedRows = try db.delete(id: id)
        let afterDelete = try db.count()
        let isGone = try db.fetch(id: id) == nil
        self.record("delete + count", deletedRows == 1 && afterDelete == Int64(2) && isGone, "삭제 행 \(deletedRows) · 남은 행 \(afterDelete)")
    }

    /// 트랜잭션 커밋은 전부 반영, 블록에서 throw하면 전부 롤백.
    func checkTransaction(_ db: PlaceDatabase) throws {
        let before = try db.count()
        try db.performInTransaction { tx in
            for index in 1...3 {
                _ = try tx.insert(Place(id: nil, name: "커밋 \(index)", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), memo: nil, createdAt: Date()))
            }
        }
        let afterCommit = try db.count()
        self.record("트랜잭션 커밋", afterCommit == before + 3, "\(before) → \(afterCommit)")

        var isRolledBack = false
        do {
            try db.performInTransaction { tx in
                _ = try tx.insert(Place(id: nil, name: "롤백 1", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), memo: nil, createdAt: Date()))
                _ = try tx.insert(Place(id: nil, name: "롤백 2", coordinate: MapCoordinate(latitude: 37.5, longitude: 127.0), memo: nil, createdAt: Date()))
                throw DatabaseRollbackProbe()
            }
        } catch {
            isRolledBack = error is DatabaseRollbackProbe
        }
        let afterRollback = try db.count()
        self.record("트랜잭션 롤백", isRolledBack && afterRollback == afterCommit, "오류 전달 \(isRolledBack) · \(afterCommit) → \(afterRollback)")
    }

    /// NOT NULL 위반이 Swift `Error`로 잡히는지.
    func checkConstraint(_ db: PlaceDatabase) {
        do {
            try db.insertRaw(name: nil, latitude: 0.0, longitude: 0.0)
            self.record("제약 위반 → Error", false, "예외 없이 들어감")
        } catch {
            self.record("제약 위반 → Error", true, "\(error)")
        }
    }

    func record(_ title: String, _ isPassed: Bool, _ detail: String) {
        self.checks.append(DatabaseCheck(id: self.checks.count, title: title, isPassed: isPassed, detail: detail))
        if isPassed {
            logger.info("DB: ✅ \(title) — \(detail)")
        } else {
            logger.error("DB: ❌ \(title) — \(detail)")
        }
    }

    static func close(_ db: PlaceDatabase) {
        do {
            try db.close()
        } catch {
            logger.error("DB: close 실패 \(error)")
        }
    }

    /// Application Support 아래 검증용 DB 경로를 만들고 이전 파일을 지운다.
    static func prepareDatabasePath() throws -> String {
        let directory = URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("d1-places.sqlite").path
        for suffix in ["", "-journal", "-wal", "-shm"] {
            if FileManager.default.fileExists(atPath: path + suffix) {
                try FileManager.default.removeItem(atPath: path + suffix)
            }
        }
        logger.info("DB: 경로 \(path)")
        return path
    }
}
