import XCTest
@testable import JammLab

final class MusicStructureRegionsTests: XCTestCase {
    func testProjectionKeepsOrdinaryNotesAndExactShortSections() throws {
        let section = MusicSection(startTime: 0.1, endTime: 0.12, function: .intro)
        let state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(sections: [section]))
        let ordinary = TimecodedNote(kind: .region, time: 1, duration: 2, title: "Practice")
        let notes = try MusicStructureRegions.projectedNotes([ordinary], state: state, duration: 10)
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(notes.last, ordinary)
        let projected = try XCTUnwrap(notes.first)
        XCTAssertEqual(projected.structureSectionID, section.id)
        XCTAssertEqual(projected.time, 0.1)
        XCTAssertEqual(projected.regionEndTime, 0.12, accuracy: 1e-14)
        XCTAssertEqual(ProjectStateNormalizer.normalizedNote(projected, duration: 10), projected)
        XCTAssertEqual(projected.regionInteractionRange(audioDuration: 10).start, section.startTime)
        XCTAssertEqual(projected.regionInteractionRange(audioDuration: 10).end, section.endTime, accuracy: 1e-14)
        let moved = projected.regionInteractionRange(audioDuration: 10).offset(by: 1, trackDuration: 10, minimumLength: projected.regionMinimumLength(default: 0.5))
        XCTAssertEqual(moved.duration, section.endTime - section.startTime, accuracy: 1e-14)
        let regularShort = TimecodedNote(kind: .region, time: 0.1, duration: 0.02, title: "Ordinary")
        XCTAssertEqual(regularShort.regionInteractionRange(audioDuration: 10).duration, 0.5, accuracy: 1e-14)
    }

    func testLinksRejectDanglingDuplicatesAndMarkerLinks() throws {
        let section = MusicSection(startTime: 0, endTime: 1, function: .verse)
        let state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(sections: [section]))
        let note = TimecodedNote(kind: .region, time: 0, duration: 1, title: "Verse", structureSectionID: section.id)
        var duplicate = note
        duplicate.id = UUID()
        var marker = note
        marker.kind = .marker
        var dangling = note
        dangling.structureSectionID = UUID()
        for notes in [[note, duplicate], [marker], [dangling]] {
            XCTAssertThrowsError(try MusicStructureRegions.projectedNotes(notes, state: state, duration: 10))
        }
        XCTAssertThrowsError(try MusicStructureRegions.projectedNotes([note], state: nil, duration: 10))
    }

    func testProjectMigrationProjectionAndStyleRoundTrip() throws {
        let imported = try StructureAnalysisResultImporter().importResult(musicStructureFixture("phase1-result-v1"), audioDuration: 183.8470068027211)
        var project = JammLabProject(audioBookmarkData: Data(), audioDisplayName: "fixture", audioDuration: imported.state.audio.duration, notes: [], loopStart: 0, loopEnd: 1, playbackRate: 1, pitchShiftSemitones: 0, musicStructureState: imported.state)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        // Strip projections from encoded JSON to model a document produced by Phase 2.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(project)) as? [String: Any])
        json["notes"] = []
        project = try decoder.decode(JammLabProject.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(project.notes.count, 11)
        XCTAssertEqual(project.musicStructureState, imported.state)
        project.notes[0].customColorHex = "#123456"
        project.notes[0].comment = "Practice this"
        let loaded = try decoder.decode(JammLabProject.self, from: encoder.encode(project))
        XCTAssertEqual(loaded.notes, project.notes)
        XCTAssertEqual(loaded.musicStructureState, imported.state)
    }

    func testDeletingEverySectionKeepsEmptyEditedAndAutomatic() throws {
        let section = MusicSection(startTime: 0, endTime: 1, function: .verse)
        let state = MusicStructureState(audio: StructureAudioReference(duration: 10), automaticStructure: MusicStructure(sections: [section]))
        let edited = try MusicStructureRegions.applying(.delete, sectionID: section.id, to: state, duration: 10)
        XCTAssertEqual(edited.effectiveStructure?.sections, [])
        XCTAssertEqual(edited.automaticStructure, state.automaticStructure)
        XCTAssertEqual(try MusicStructureRegions.projectedNotes([], state: edited, duration: 10), [])
    }
}
