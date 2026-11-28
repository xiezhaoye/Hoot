import AppKit
import XCTest
@testable import ShotPadCore

final class EditorHandoffTests: XCTestCase {
    func testCaptureBoardKeepsVisibleLayerOrderAndEditableObjects() throws {
        let doc = EditorDocument(image: solid(160, 120, .white))
        let crossing = Annotation(.line(CGPoint(x: 0, y: 27), CGPoint(x: 155, y: 27)), color: .red)
        let rect = Annotation(.rect(CGRect(x: 46, y: 41, width: 39, height: 31)),
                              color: .red, lineWidth: 4)
        doc.add([crossing, rect])
        doc.beginPatch(image: solid(20, 20, .black), rect: CGRect(x: 55, y: 35, width: 20, height: 20))
        let region = CGRect(x: 20, y: 20, width: 100, height: 80)
        let imported = try XCTUnwrap(doc.captureBoard(region: region, cornerRadius: 0,
                                                       boardSize: CGSize(width: 180, height: 140)))
        XCTAssertEqual(imported.state.annotations.map(\.id), [rect.id])
        XCTAssertEqual(imported.patches.map(\.id), doc.patches.map(\.id))
        XCTAssertEqual(imported.state.order, [rect.id] + doc.patches.map(\.id))
        XCTAssertFalse(imported.canUndo)

        let expected = try XCTUnwrap(doc.composite().cropping(to: region))
        let actual = try XCTUnwrap(imported.composite().cropping(to: CGRect(x: 40, y: 30, width: 100, height: 80)))
        let expectedPixels = Renderer.render(base: expected, annotations: [])
        let actualPixels = Renderer.render(base: actual, annotations: [])
        XCTAssertEqual(expectedPixels.dataProvider?.data as Data?, actualPixels.dataProvider?.data as Data?)
        imported.removeAnnotation(rect.id)
        XCTAssertTrue(imported.canUndo)
        imported.undo()
        XCTAssertNotNil(imported.annotation(rect.id))
    }

    func testCompositeCacheInvalidatesOnEditHideAndUndo() {
        let doc = EditorDocument(image: solid(100, 100, .white))
        let initial = doc.composite()
        XCTAssertTrue(initial === doc.composite())
        let rect = Annotation(.rect(CGRect(x: 20, y: 20, width: 60, height: 60)), color: .red, lineWidth: 4)
        doc.add(rect)
        XCTAssertLessThan(pixel(doc.composite(), 20, 40).1, 100)
        doc.hiddenAnnotationID = rect.id
        XCTAssertEqual(pixel(doc.composite(), 20, 40).1, 255)
        XCTAssertLessThan(pixel(doc.composite(includeEditing: true), 20, 40).1, 100)
        doc.hiddenAnnotationID = nil
        doc.undo()
        XCTAssertEqual(pixel(doc.composite(), 20, 40).1, 255)
    }

    func testArchiveSourceRetainsEditSnapshotAcrossSubsequentChanges() async throws {
        let doc = EditorDocument(image: solid(100, 100, .white))
        let rect = Annotation(.rect(CGRect(x: 20, y: 20, width: 60, height: 60)), color: .red)
        doc.add(rect)
        let source = doc.archiveSource()
        doc.undo()
        let encoded = try await Task.detached { try source.encode() }.value
        let restored = try EditorDocument.restore(from: encoded)
        XCTAssertNotNil(restored.annotation(rect.id))
        XCTAssertTrue(restored.canUndo)
        XCTAssertNil(doc.annotation(rect.id))
    }
}

extension HistoryTests {
    func testIndexWriteFailurePreservesIndexMembershipAndOldImage() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: directory) }
        let history = HistoryStore(directory: directory, limit: 1)
        let prior = try history.addChecked(solid(8, 8, .red))
        let index = directory.appendingPathComponent("index.json")
        let backup = try Data(contentsOf: index)
        try fm.removeItem(at: index)
        try fm.createDirectory(at: index, withIntermediateDirectories: false)

        XCTAssertThrowsError(try history.addChecked(solid(12, 12, .black)))
        XCTAssertThrowsError(try history.updateChecked(prior.id, with: solid(16, 16, .black)))
        XCTAssertThrowsError(try history.removeChecked(prior.id))
        XCTAssertEqual(history.entries.map(\.id), [prior.id])
        XCTAssertEqual(history.image(for: prior.id)?.width, 8)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path).count, 2)

        try fm.removeItem(at: index)
        try backup.write(to: index)
        XCTAssertEqual(HistoryStore(directory: directory).entries.map(\.id), [prior.id])
    }

    func testCorruptIndexIsNeverReplacedByEmptyHistory() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: directory) }
        let history = HistoryStore(directory: directory)
        let prior = try history.addChecked(solid(8, 8, .red))
        let index = directory.appendingPathComponent("index.json")
        let invalid = Data("incomplete".utf8)
        try invalid.write(to: index)

        let reopened = HistoryStore(directory: directory)
        XCTAssertThrowsError(try reopened.addChecked(solid(12, 12, .black)))
        XCTAssertEqual(try Data(contentsOf: index), invalid)
        XCTAssertTrue(fm.fileExists(atPath: directory.appendingPathComponent(try XCTUnwrap(prior.fileName)).path))
    }
}
