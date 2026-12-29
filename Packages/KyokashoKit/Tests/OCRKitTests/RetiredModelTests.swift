// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

final class RetiredModelTests: XCTestCase {
    /// Seuls leurs dossiers partent, même incomplets ; les autres modèles restent ; rejouer ne fait rien.
    func testRemovesOnlyItsOwnFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for id in RetiredModel.folders + [ModelSpec.qwen35chat4b.id] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(id), withIntermediateDirectories: true)
            try Data([1]).write(to: root.appendingPathComponent(id + "/config.json"))
        }
        XCTAssertTrue(try RetiredModel.remove(from: ModelStore(root: root)))
        XCTAssertFalse(try RetiredModel.remove(from: ModelStore(root: root)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [ModelSpec.qwen35chat4b.id])
    }

    func testOldConversationsGoOnWithQwen35() {
        XCTAssertEqual(RetiredModel.current("qwen3vl4b"), ModelSpec.qwen35chat4b.id)
        XCTAssertEqual(RetiredModel.current("local-abc"), "local-abc")
        XCTAssertFalse(ModelSpec.all.contains { $0.id == RetiredModel.id })
    }

    /// Mise à jour de l'app : NDLOCR-Lite v1 continue, puis la v2 prend la suite d'un coup, sans mélange.
    func testNDLOCRv1ServesUntilV2IsComplete() throws {
        let store = ModelStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try FileManager.default.createDirectory(at: store.directory(.ndlocr), withIntermediateDirectories: true)
        func add(_ name: String) throws { try Data([1]).write(to: store.url(.ndlocr, name)) }
        XCTAssertFalse(store.hasNDLOCRv1)
        for name in ModelSpec.ndlocrV1Files + ["parseq100.onnx", "NDLmoji.yaml", "deim-v2.onnx"] { try add(name) }
        XCTAssertTrue(store.hasNDLOCRv1)
        XCTAssertEqual(store.ndlocrURL("deim.onnx").lastPathComponent, "deim.onnx")
        for name in ["parseq30-v2.onnx", "parseq50-v2.onnx"] { try add(name) }
        XCTAssertTrue(store.isInstalled(.ndlocr))
        XCTAssertFalse(store.hasNDLOCRv1)
        XCTAssertEqual(ModelSpec.ndlocrV1Files.map { store.ndlocrURL($0).lastPathComponent }, ["deim-v2.onnx", "parseq30-v2.onnx", "parseq50-v2.onnx"])
        XCTAssertEqual(store.ndlocrURL("parseq100.onnx").lastPathComponent, "parseq100.onnx")
    }
}
