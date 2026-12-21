import XCTest
@testable import HEX

final class CXGIFSearchPadTests: XCTestCase {
    typealias Input = CXGIFSearchPadInput

    func testInsertCapsAtSixtyCharacters() {
        let full = String(repeating: "a", count: 59)
        XCTAssertEqual(Input.inserting("bc", into: full).count, 60)
        XCTAssertEqual(Input.inserting("z", into: full + "b"), full + "b")
        XCTAssertEqual(Input.clamped(String(repeating: "x", count: 80)).count, 60)
    }

    func testLibraryDraftCanGrowBeyondSearchLimit() {
        let body = String(repeating: "é", count: 2047)
        XCTAssertEqual(Input.inserting("ab", into: body, maximum: 2048), body + "a")
        XCTAssertEqual(Input.inserting("a", into: body, maximum: 2047), body)
    }

    func testSpaceNeverLeadsOrDoubles() {
        XCTAssertEqual(Input.spacing(""), "")
        XCTAssertEqual(Input.spacing("cat"), "cat ")
        XCTAssertEqual(Input.spacing("cat "), "cat ")
    }

    func testDeletes() {
        XCTAssertEqual(Input.deletingBackward("cat"), "ca")
        XCTAssertEqual(Input.deletingBackward(""), "")
        XCTAssertEqual(Input.deletingWord("happy cat  "), "happy ")
        XCTAssertEqual(Input.deletingWord("happy"), "")
    }

    func testSubmissionTrimsAndRefusesBlank() {
        XCTAssertNil(Input.submission("   "))
        XCTAssertEqual(Input.submission("  dance party "), "dance party")
    }

    func testEveryRowSpansTheFullWidth() {
        for plane in [Input.Plane.letters, .numbers, .symbols] {
            let rows = Input.rows(plane)
            XCTAssertEqual(rows.count, 4)
            for row in rows {
                XCTAssertEqual(row.reduce(0) { $0 + $1.span }, 10, accuracy: 0.001, "\(plane)")
            }
        }
    }

    func testIdentifiers() {
        let letters = Input.rows(.letters).flatMap { $0 }.map(\.key)
        let ids = Set(letters.map(Input.identifier))
        for c in "abcdefghijklmnopqrstuvwxyz" { XCTAssertTrue(ids.contains("cx.gif.key.\(c)")) }
        XCTAssertTrue(ids.contains("cx.gif.key.search"))
        XCTAssertTrue(ids.contains("cx.gif.key.delete"))
    }
}
