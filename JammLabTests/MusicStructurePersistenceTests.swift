import XCTest
@testable import JammLab

final class MusicStructurePersistenceTests: XCTestCase {
    func testActualResultImportSaveLoad() throws {
        let imported = try StructureAnalysisResultImporter().importResult(musicStructureFixture("phase1-result-v1"), audioDuration: 183.8470068027211)
        let project = project(state: imported.state)
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("real.jammlab")
        let service = ProjectDocumentService()
        try service.save(project, to: url)
        let loaded = try service.load(from: url)
        XCTAssertEqual(loaded.musicStructureState, imported.state)
        XCTAssertEqual(loaded.tempoBPM, project.tempoBPM)
        XCTAssertEqual(loaded.beatGridSettings, project.beatGridSettings)
        XCTAssertEqual(loaded.formatVersion, 16)
    }

    func testLegacyDocumentAndAbsentStructure() throws {
        let old = try JSONDecoder().decode(JammLabProject.self, from: musicStructureFixture("legacy-project-v16"))
        XCTAssertNil(old.musicStructureState)
        XCTAssertEqual(old.audioDuration, 10)
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("musicStructureState"))
        XCTAssertNil(try JSONDecoder().decode(JammLabProject.self, from: data).musicStructureState)
    }

    func testEditedAndAutomaticRoundTripGroupsAndOptionals() throws {
        let group = StructuralGroup(label: "A")
        let automatic = MusicStructure(sections: [MusicSection(startTime: 0, endTime: 10, function: .verse)])
        var edited = automatic
        edited.sections[0].structuralGroupID = group.id
        edited.sections[0].structuralVariant = 2
        edited.sections[0].customName = "My verse"
        edited.sections[0].confidence = 0.75
        edited.sections[0].origin = .manual
        edited.sections[0].function = SectionFunction(rawValue: "future-function")
        edited.structuralGroups = [group]
        var state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: automatic, editedStructure: edited)
        for override in [edited, MusicStructure()] {
            state.editedStructure = override
            let roundTrip = try JSONDecoder().decode(JammLabProject.self, from: JSONEncoder().encode(project(state: state)))
            XCTAssertEqual(roundTrip.musicStructureState, state)
            XCTAssertEqual(roundTrip.musicStructureState?.effectiveStructure, override)
            XCTAssertEqual(roundTrip.musicStructureState?.automaticStructure, automatic)
        }
    }

    func testInvalidAndFuturePersistedStructureRejectedWithoutDroppingIt() throws {
        let valid = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(sections: [MusicSection(startTime: 0, endTime: 10, function: .verse)]))
        var invalid = valid
        invalid.automaticStructure?.sections[0].endTime = 12
        XCTAssertThrowsError(try JSONEncoder().encode(project(state: invalid)))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project(state: valid))) as? [String: Any])
        var structure = try XCTUnwrap(object["musicStructureState"] as? [String: Any])
        structure["schemaVersion"] = 99
        object["musicStructureState"] = structure
        XCTAssertThrowsError(try JSONDecoder().decode(JammLabProject.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    func testOptionalArtifactResolutionAndSaveAsMissingFiles() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source/project.jammlab")
        let destination = directory.appendingPathComponent("destination/project.jammlab")
        let refs = StructureArtifactReferences(projectRelativeDirectory: "analysis/structure", rawResult: "raw_result.json")
        let raw = source.deletingLastPathComponent().appendingPathComponent("analysis/structure/raw_result.json")
        try FileManager.default.createDirectory(at: raw.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: raw)
        let store = ProjectArtifactStore()
        XCTAssertNotNil(store.structureArtifactURL(named: "raw_result.json", references: refs, projectURL: source))
        XCTAssertNil(store.structureArtifactURL(named: "../raw_result.json", references: refs, projectURL: source))
        let state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(), artifacts: refs)
        let service = ProjectDocumentService()
        try service.save(project(state: state), to: destination)
        XCTAssertEqual(try service.load(from: destination).musicStructureState, state)
        XCTAssertNil(store.structureArtifactURL(named: "raw_result.json", references: refs, projectURL: destination))
    }

    private func project(state: MusicStructureState) -> JammLabProject {
        JammLabProject(audioBookmarkData: Data(), audioDisplayName: "fixture.wav", audioDuration: state.audio.duration, notes: [], loopStart: 0, loopEnd: state.audio.duration, playbackRate: 1, pitchShiftSemitones: 0, tempoBPM: 123, beatGridSettings: BeatGridSettings(bpm: 123), musicStructureState: state)
    }
}
