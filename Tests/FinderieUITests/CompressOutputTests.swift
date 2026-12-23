import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 압축 결과가 이미 있는 ZIP을 말없이 덮어쓰지 않는지
@MainActor
final class CompressOutputTests: XCTestCase {
    private var dir: URL!
    private var defaultsName: String!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("CompressOutputTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defaultsName = "CompressOutputTests-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults().removePersistentDomain(forName: defaultsName)
    }

    private func model() -> AppModel {
        AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: defaultsName)!)
    }

    private func write(_ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    private func waitForJobs(_ m: AppModel) async throws {
        for _ in 0..<200 where m.jobs.contains(where: \.isActive) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(m.jobs.map(\.phase), m.jobs.map { _ in .done })
    }

    /// ZIP 이름 → 안에 든 파일
    private func zips() throws -> [String: [String]] {
        var found: [String: [String]] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name.hasSuffix(".zip") {
            found[name] = try ZipReader.entries(of: dir.appendingPathComponent(name)).map(\.name)
        }
        return found
    }

    func testQueuedJobsWithTheSameNameKeepBothZips() async throws {
        let m = model()
        m.compressNow([try write("보고서.txt")])
        m.compressNow([try write("보고서.csv")])
        try await waitForJobs(m)
        XCTAssertEqual(try zips(), ["보고서.zip": ["보고서.txt"], "보고서 2.zip": ["보고서.csv"]])
        XCTAssertEqual(m.jobs.map { $0.resultURL?.lastPathComponent }, ["보고서.zip", "보고서 2.zip"], "카드가 진짜 결과를 가리킨다")
    }

    func testDraftDoesNotReplaceZipMadeWhileItWasOpen() async throws {
        let m = model()
        let draft = CompressDraft(urls: [try write("보고서.txt")])
        m.compressNow([try write("보고서.csv")])
        try await waitForJobs(m)
        m.compressFromDraft(draft)
        try await waitForJobs(m)
        XCTAssertEqual(try zips(), ["보고서.zip": ["보고서.csv"], "보고서 2.zip": ["보고서.txt"]])
    }

    func testPickedPathReplacesOnlyAFileThatWasThereWhenPicked() async throws {
        let picked = dir.appendingPathComponent("보낼 것.zip")
        try Data("옛 파일".utf8).write(to: picked)
        // 저장 창이 "대치할까요?"를 묻고 사용자가 고른 경우
        let replacing = CompressDraft(urls: [try write("보고서.txt")])
        replacing.pick(picked)
        // 고를 때는 없던 이름
        let fresh = dir.appendingPathComponent("새 이름.zip")
        let first = CompressDraft(urls: [try write("가.txt")]), second = CompressDraft(urls: [try write("나.txt")])
        first.pick(fresh)
        second.pick(fresh)

        let m = model()
        for draft in [replacing, first, second] { m.compressFromDraft(draft) }
        try await waitForJobs(m)
        XCTAssertEqual(try zips(), ["보낼 것.zip": ["보고서.txt"], "새 이름.zip": ["가.txt"], "새 이름 2.zip": ["나.txt"]])
    }

    func testWriterReportsTheNameItActuallyUsed() throws {
        let output = dir.appendingPathComponent("자료.zip")
        try Data("먼저 있던 것".utf8).write(to: output)
        let stats = try ZipWriter.compress([try write("가.txt")], to: output, options: ZipOptions(), replaceExisting: false)
        XCTAssertEqual(stats.output.lastPathComponent, "자료 2.zip")
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "먼저 있던 것")
    }
}
