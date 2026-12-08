import XCTest
@testable import JammLab

final class MusicStructureDomainTests: XCTestCase {
    func testEmptyPartialAndAdjacentStructures() throws {
        for sections in [[], [section(1, 3)], [section(0, 3), section(3, 10)]] {
            try MusicStructureValidation.validate(MusicStructure(sections: sections), duration: 10)
        }
    }

    func testInvalidIntervalsAndDurations() {
        for (start, end) in [(-1.0, 2.0), (1, 1), (3, 2), (0, 11), (.nan, 2), (0, .infinity)] {
            XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(sections: [section(start, end)]), duration: 10))
        }
        for duration in [0, -1, Double.nan, .infinity] {
            XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(), duration: duration))
        }
    }

    func testOrderOverlapAndDuplicateIDs() {
        let first = section(0, 4)
        var duplicate = section(4, 6)
        duplicate.id = first.id
        let cases: [([MusicSection], MusicStructureValidationError.Code)] = [
            ([section(5, 6), first], .order), ([first, section(3, 7)], .overlap), ([first, duplicate], .duplicateID)
        ]
        for (sections, code) in cases {
            XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(sections: sections), duration: 10)) {
                XCTAssertEqual(($0 as? MusicStructureValidationError)?.code, code)
            }
        }
    }

    func testGroupsVariantsAndConfidence() throws {
        let group = StructuralGroup(label: "A")
        var value = section(0, 5)
        value.structuralGroupID = group.id
        value.structuralVariant = 1
        value.confidence = 0.8
        let structure = MusicStructure(sections: [value], structuralGroups: [group])
        try MusicStructureValidation.validate(structure, duration: 10)
        XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(sections: [value]), duration: 10))
        XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(structuralGroups: [group, group]), duration: 10))
        for confidence: Float in [-1, 1.01, .nan, .infinity] {
            value.confidence = confidence
            XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(sections: [value], structuralGroups: [group]), duration: 10))
        }
        value.confidence = nil
        value.structuralVariant = -1
        XCTAssertThrowsError(try MusicStructureValidation.validate(MusicStructure(sections: [value], structuralGroups: [group]), duration: 10))
    }

    func testUnknownPersistedValuesAndEffectiveEmptyOverride() throws {
        var value = section(0, 2)
        value.function = SectionFunction(rawValue: "future-function")
        value.origin = SectionOrigin(rawValue: "future-origin")
        var state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(sections: [value]))
        XCTAssertEqual(state.effectiveStructure, state.automaticStructure)
        state.editedStructure = MusicStructure()
        XCTAssertEqual(state.effectiveStructure?.sections, [])
        let roundTrip = try JSONDecoder().decode(MusicStructureState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(roundTrip, state)
        XCTAssertEqual(roundTrip.automaticStructure?.sections.first?.function.knownValue, .unknown)
        XCTAssertNil(MusicStructureState(audio: StructureAudioReference(duration: 10)).effectiveStructure)
    }

    private func section(_ start: Double, _ end: Double) -> MusicSection {
        MusicSection(startTime: start, endTime: end, function: .verse)
    }
}

func musicStructureFixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle(for: MusicStructureDomainTests.self).url(forResource: name, withExtension: "json", subdirectory: "Fixtures/MusicStructure"))
    return try Data(contentsOf: url)
}

func structureResultData(duration: Double = 10, sections: [[String: Any]]? = nil, fingerprint: String? = nil) throws -> Data {
    var audio: [String: Any] = ["duration": duration]
    audio["fingerprint"] = fingerprint
    return try JSONSerialization.data(withJSONObject: [
        "schema_version": 1, "audio": audio,
        "sections": sections ?? [["start": 0, "end": duration, "label": "verse", "raw_label": "verse", "confidence": NSNull()]]
    ])
}
