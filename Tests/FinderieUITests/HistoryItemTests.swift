import XCTest
@testable import FinderieUI

final class HistoryItemTests: XCTestCase {
    /// 업데이트 전에 저장된 기록(도구 종류 없음)도 그대로 읽혀야 한다
    func testOldRecordWithoutToolDecodes() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"사진.zip","isCompress":true,"detail":"압축 · 3 MB","path":"/tmp/사진.zip","date":0},
         {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"사진","isCompress":false,"detail":"풀기 · 2개 파일","path":"/tmp/사진","date":0}]
        """.data(using: .utf8)!
        let items = try JSONDecoder().decode([HistoryItem].self, from: json)
        XCTAssertEqual(items.map(\.kind), [.compress, .extract])
    }

    func testToolRoundTrips() throws {
        let item = HistoryItem(id: UUID(), name: "홍보 자료", isCompress: false, detail: "줄이기", path: "/tmp/x",
                               date: Date(), tool: .shrink)
        let back = try JSONDecoder().decode(HistoryItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back.kind, .shrink)
    }
}

final class HistoryToolDecodingTests: XCTestCase {
    /// 모르는 도구 종류가 하나 있어도 나머지 기록은 그대로 읽힌다
    func testUnknownToolDoesNotWipeHistory() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","isCompress":false,"detail":"?","path":"/tmp/a","date":0,"tool":"teleport"},
         {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"b","isCompress":false,"detail":"사진 변환","path":"/tmp/b","date":0,"tool":"convert"}]
        """.data(using: .utf8)!
        let items = try JSONDecoder().decode([HistoryItem].self, from: json)
        XCTAssertEqual(items.count, 2)
        XCTAssertNil(items[0].tool)
        XCTAssertEqual(items[1].kind, .convert)
    }

    func testAudioToolRoundTrips() throws {
        let item = HistoryItem(id: UUID(), name: "녹음 (자름).mp3", isCompress: false, detail: "소리 자르기 · 1.0초",
                               path: "/tmp/x", date: Date(), tool: .audio)
        let back = try JSONDecoder().decode(HistoryItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back.kind, .audio)
    }
}
