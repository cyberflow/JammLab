import XCTest
@testable import JammLab

final class StructureAnalysisImporterTests: XCTestCase {
    private let importer = StructureAnalysisResultImporter()
    private let digest = "sha256:" + String(repeating: "a", count: 64)

    func testRealResultPreservesMetadataAndPositiveSentinels() throws {
        let result = try importer.importResult(musicStructureFixture("phase1-result-v1"), audioDuration: 183.8470068027211)
        let state = result.state
        XCTAssertEqual(state.automaticStructure?.sections.count, 11)
        XCTAssertEqual(state.analysisMetadata?.providerCommit, "8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368")
        XCTAssertNotNil(state.analysisMetadata?.analyzedAt)
        XCTAssertEqual(state.analysisMetadata?.sectionLabels.first?.rawLabel, "start")
        XCTAssertEqual(state.automaticStructure?.sections.first?.function, .unknown)
        XCTAssertTrue(state.automaticStructure!.sections.allSatisfy { $0.origin == .automatic && $0.confidence == nil && $0.structuralGroupID == nil })
        XCTAssertNil(state.artifacts?.projectRelativeDirectory)
        XCTAssertEqual(result.identityVerification, .unverified)
    }

    func testExplicitLabelMapping() {
        for label in SectionFunction.Known.allCases {
            XCTAssertEqual(StructureAnalysisResultImporter.function(for: label.rawValue).knownValue, label)
        }
        XCTAssertEqual(StructureAnalysisResultImporter.function(for: "pre_chorus").knownValue, .preChorus)
        XCTAssertEqual(StructureAnalysisResultImporter.function(for: "post-chorus").knownValue, .postChorus)
        XCTAssertEqual(StructureAnalysisResultImporter.function(for: "new-style"), .unknown)
        XCTAssertEqual(StructureAnalysisResultImporter.function(for: "break").knownValue, .break)
    }

    func testMissingOptionalsAndFreshImportIDs() throws {
        let data = try structureResultData()
        let first = try importer.importResult(data, audioDuration: 10, audioFingerprint: digest)
        let second = try importer.importResult(data, audioDuration: 10, audioFingerprint: digest)
        XCTAssertNil(first.state.analysisMetadata?.provider)
        XCTAssertNil(first.state.analysisMetadata?.audioFingerprint)
        XCTAssertNil(first.state.artifacts)
        XCTAssertEqual(first.identityVerification, .unverified)
        XCTAssertNotEqual(first.state.automaticStructure?.sections.first?.id, second.state.automaticStructure?.sections.first?.id)
    }

    func testSchemaAndMalformedErrorsAreDistinct() throws {
        XCTAssertThrowsError(try importer.importResult(Data("{".utf8), audioDuration: 10)) {
            guard case StructureAnalysisImportError.malformed = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try importer.importResult(Data("{\"schema_version\":2}".utf8), audioDuration: 10)) {
            XCTAssertEqual($0 as? StructureAnalysisImportError, .unsupportedSchema(2))
        }
    }

    func testAudioIdentityAndDurationCompatibility() throws {
        let data = try structureResultData(fingerprint: digest)
        XCTAssertEqual(try importer.importResult(data, audioDuration: 10, audioFingerprint: digest).identityVerification, .verified)
        XCTAssertThrowsError(try importer.importResult(data, audioDuration: 10, audioFingerprint: "sha256:" + String(repeating: "b", count: 64)))
        XCTAssertThrowsError(try importer.importResult(data, audioDuration: 11))
        let clamped = try importer.importResult(data, audioDuration: 9.995)
        XCTAssertEqual(clamped.state.automaticStructure?.sections.last?.endTime, 9.995)
        XCTAssertTrue(clamped.warnings.contains { $0.contains("Normalized") })
    }

    func testSourceBoundsCannotBeRelaxedByLongerTarget() throws {
        XCTAssertThrowsError(try importer.importResult(structureResultData(sections: [item(0, 10.004)]), audioDuration: 10.005)) {
            XCTAssertEqual(($0 as? MusicStructureValidationError)?.code, .interval)
        }
    }

    func testInvalidSectionsAndConfidenceRejected() throws {
        for sections in [
            [item(2, 1)], [item(-1, 3)], [item(0, 11)], [item(2, 4), item(0, 2)],
            [item(0, 4), item(3, 5)], [item(2, 2, raw: "start")], [item(0, 2, confidence: 0.8)]
        ] {
            XCTAssertThrowsError(try importer.importResult(structureResultData(sections: sections), audioDuration: 10))
        }
    }

    func testOnlyZeroWidthEndpointSentinelsExcludedAndUnknownPreserved() throws {
        let result = try importer.importResult(structureResultData(sections: [item(0, 0, raw: "start"), item(0, 10, raw: "unseen"), item(10, 10, raw: "end")]), audioDuration: 10)
        XCTAssertEqual(result.state.automaticStructure?.sections.count, 1)
        XCTAssertEqual(result.state.analysisMetadata?.sectionLabels.first?.rawLabel, "unseen")
    }

    func testUnsafeArtifactsRejected() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: structureResultData()) as? [String: Any])
        for path in ["/tmp/raw.json", "../raw.json", "bundle/../../raw.json"] {
            json["artifacts"] = ["raw_result": path]
            XCTAssertThrowsError(try importer.importResult(JSONSerialization.data(withJSONObject: json), audioDuration: 10))
        }
    }

    private func item(_ start: Double, _ end: Double, raw: String = "verse", confidence: Double? = nil) -> [String: Any] {
        ["start": start, "end": end, "label": raw, "raw_label": raw, "confidence": confidence.map { $0 as Any } ?? NSNull()]
    }
}
