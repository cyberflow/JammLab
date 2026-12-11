import Foundation

extension AudioPlayerViewModel {
    var regionNotes: [TimecodedNote] {
        notes.filter(\.isRegion)
    }

    func addNoteAtCurrentTime() {
        addNote(at: currentTime)
    }

    func addNote(at time: TimeInterval) {
        performUndoableEdit("Add Marker") {
            guard duration > 0 else { return }

            let clampedTime = snappedTimelineTime(time)
            let note = TimecodedNote(
                time: clampedTime,
                title: "Marker \(notes.count + 1)"
            )
            notes.append(note)
            notes.sort { $0.time < $1.time }
        }
    }

    func addTempoTimeSignatureMarker(
        at time: TimeInterval,
        bpm: Double,
        beatsPerBar: Int,
        beatUnit: Int? = nil,
        setsNewFirstBeat: Bool = false
    ) {
        performUndoableEdit("Add Tempo / Time Signature Marker") {
            guard duration > 0 else { return }

            let clampedTime = snappedTimelineTime(time)
            guard let payload = tempoMarkerPayload(
                at: clampedTime,
                bpm: bpm,
                beatsPerBar: beatsPerBar,
                beatUnit: beatUnit,
                setsNewFirstBeat: setsNewFirstBeat
            ) else { return }
            let note = TimecodedNote(
                time: clampedTime,
                title: payload.title,
                metadata: payload.metadata
            )
            notes.append(note)
            notes.sort { $0.time < $1.time }
            clearNotationMeasureSelection()
            markBeatGridManual()
            applyNotationAffectingTempoMapChange()
        }
    }

    func saveCurrentLoopRegionAsRegion() {
        performUndoableEdit("Add Region") {
            guard duration > 0, loopRegion.end > loopRegion.start else { return }

            let regionCount = notes.filter(\.isRegion).count
            let note = TimecodedNote(
                kind: .region,
                time: loopRegion.start,
                duration: loopRegion.duration,
                title: "Region \(regionCount + 1)"
            )
            notes.append(note)
            selectedRegionID = note.id
            activeLoopRegionID = nil
            notes.sort { $0.time < $1.time }
        }
    }

    func activateInspectorItem(_ note: TimecodedNote) {
        if note.isRegion {
            activateRegionAsLoopAndMoveMarker(id: note.id)
            return
        }

        seek(to: note.time)
    }

    func selectRegion(id: TimecodedNote.ID?, shouldSeek: Bool = false) {
        guard let id else {
            selectedRegionID = nil
            return
        }

        guard let note = notes.first(where: { $0.id == id && $0.isRegion }) else { return }

        selectedRegionID = id

        if shouldSeek {
            seek(to: note.time)
        }
    }

    func activateRegionAsLoop(id: TimecodedNote.ID) {
        performUndoableEdit("Activate Region Loop") {
            guard let note = notes.first(where: { $0.id == id && $0.isRegion }) else { return }

            selectedRegionID = id
            activeLoopRegionID = id
            loopRegion = LoopRegion(start: note.time, end: note.regionEndTime).clamped(to: duration)
            applyLoopConfiguration()
        }
    }

    func activateRegionAsLoopAndMoveMarker(id: TimecodedNote.ID) {
        guard let note = notes.first(where: { $0.id == id && $0.isRegion }) else { return }

        activateRegionAsLoop(id: id)
        setPlaybackMarkerExactly(to: note.time, shouldSeek: playbackState != .playing)
        refreshProjectModifiedState()
    }

    func locateRegionStart(id: TimecodedNote.ID) {
        guard let note = notes.first(where: { $0.id == id && $0.isRegion }) else { return }

        selectedRegionID = id
        setPlaybackMarkerExactly(to: note.time)
        refreshProjectModifiedState()
    }

    func focusRegion(id: TimecodedNote.ID) {
        guard notes.contains(where: { $0.id == id && $0.isRegion }) else { return }
        selectedRegionID = id
    }

    func regionEdgeDrag(id: TimecodedNote.ID, edge: LoopHandleEdge, gridTimes: [TimeInterval]) -> RegionEdgeDrag? {
        guard let note = notes.first(where: { $0.id == id && $0.isRegion }) else { return nil }
        var range = LoopRegion(start: note.time, end: note.regionEndTime)
        var lower = 0.0
        var upper = duration
        if let sectionID = note.structureSectionID,
           let sections = musicStructureState?.effectiveStructure?.sections,
           let index = sections.firstIndex(where: { $0.id == sectionID }) {
            range = LoopRegion(start: sections[index].startTime, end: sections[index].endTime)
            if index > 0 { lower = sections[index - 1].endTime }
            if index + 1 < sections.count { upper = sections[index + 1].startTime }
        }
        let minimum = min(range.duration, note.regionMinimumLength(default: activeRangeMinimumLength))
        switch edge {
        case .start: upper = min(range.end.nextDown, range.end - minimum)
        case .end: lower = max(range.start.nextUp, range.start + minimum)
        }
        guard lower <= upper else { return nil }
        let limits = lower...upper
        return RegionEdgeDrag(edge: edge, original: range, limits: limits, gridTimes: gridTimes.filter(limits.contains))
    }

    func commitRegionEdge(id: TimecodedNote.ID, drag: RegionEdgeDrag, range: LoopRegion) {
        guard let current = regionEdgeDrag(id: id, edge: drag.edge, gridTimes: []),
              current.original == drag.original, range != current.original else { return }
        let time = drag.edge == .start ? range.start : range.end
        guard current.limits.contains(time),
              let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let updated = drag.edge == .start
            ? LoopRegion(start: time, end: current.original.end)
            : LoopRegion(start: current.original.start, end: time)
        performUndoableEdit("Edit Region") {
            applyRegionRange(updated, at: index)
        }
    }

    func updateRegionRange(id: TimecodedNote.ID, start: TimeInterval, end: TimeInterval) {
        performUndoableEdit("Edit Region") {
            guard let index = notes.firstIndex(where: { $0.id == id && $0.isRegion }) else { return }

            let note = notes[index]
            let linkedSection = note.structureSectionID.flatMap { sectionID in
                musicStructureState?.effectiveStructure?.sections.first { $0.id == sectionID }
            }
            let currentStart = linkedSection?.startTime ?? note.time
            let currentEnd = linkedSection?.endTime ?? note.regionEndTime
            let startChanged = linkedSection != nil
                ? !MusicStructureRegions.sameInteractionTime(start, currentStart) : start != currentStart
            let endChanged = linkedSection != nil
                ? !MusicStructureRegions.sameInteractionTime(end, currentEnd) : end != currentEnd
            if linkedSection != nil, !startChanged, !endChanged { return }

            // An edge drag must not snap its stationary opposite edge onto a neighboring section.
            // Use the authoritative endpoint, avoiding time + duration round-trip drift.
            let snappedStart = !startChanged ? linkedSection?.startTime ?? snappedTimelineTime(start) : snappedTimelineTime(start)
            let snappedEnd = !endChanged ? linkedSection?.endTime ?? snappedTimelineTime(end) : snappedTimelineTime(end)
            let updatedRange = LoopRegion(start: snappedStart, end: snappedEnd)
                .clamped(to: duration, minimumLength: notes[index].regionMinimumLength(default: activeRangeMinimumLength))
            guard currentStart != updatedRange.start || currentEnd != updatedRange.end else { return }
            applyRegionRange(updatedRange, at: index)
        }
    }

    private func applyRegionRange(_ updatedRange: LoopRegion, at index: Int) {
        let id = notes[index].id
        guard prepareLinkedStructureEdit(noteID: id, edit: .range(start: updatedRange.start, end: updatedRange.end)) else { return }
        notes[index].kind = .region
        notes[index].time = updatedRange.start
        notes[index].duration = updatedRange.duration
        notes.sort { $0.time < $1.time }

        // Region editing is intentionally independent from the current loop range.
        if activeLoopRegionID == id {
            activeLoopRegionID = nil
            applyLoopConfiguration()
        }
    }

    func updateNoteTitle(id: TimecodedNote.ID, title: String) {
        performUndoableEdit("Rename Marker") {
            guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
            guard !notes[index].isTempoTimeSignatureMarker else { return }

            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackTitle = notes[index].isRegion ? "Region" : "Marker"
            let updatedTitle = trimmedTitle.isEmpty ? fallbackTitle : trimmedTitle
            guard notes[index].title != updatedTitle else { return }
            guard prepareLinkedStructureEdit(noteID: id, edit: .rename(updatedTitle)) else { return }
            notes[index].title = updatedTitle
        }
    }

    func updateTempoTimeSignatureMarker(
        id: TimecodedNote.ID,
        bpm: Double,
        beatsPerBar: Int,
        beatUnit: Int? = nil,
        setsNewFirstBeat: Bool = false
    ) {
        performUndoableEdit("Edit Tempo / Time Signature Marker") {
            guard let index = notes.firstIndex(where: { $0.id == id && $0.isTempoTimeSignatureMarker }) else { return }

            let time = notes[index].time
            let resolvedBeatUnit = beatUnit
                ?? notes[index].tempoTimeSignaturePayload?.beatUnit
            guard let payload = tempoMarkerPayload(
                at: time,
                bpm: bpm,
                beatsPerBar: beatsPerBar,
                beatUnit: resolvedBeatUnit,
                setsNewFirstBeat: setsNewFirstBeat,
                excluding: id
            ) else {
                notes.remove(at: index)
                clearNotationMeasureSelection()
                markBeatGridManual()
                applyNotationAffectingTempoMapChange()
                return
            }

            notes[index].metadata = payload.metadata
            notes[index].title = payload.title
            notes.sort { $0.time < $1.time }
            clearNotationMeasureSelection()
            markBeatGridManual()
            applyNotationAffectingTempoMapChange()
        }
    }

    func updateNoteColor(id: TimecodedNote.ID, color: MarkerColor) {
        performUndoableEdit("Change Marker Color") {
            guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
            guard notes[index].color != color || notes[index].customColorHex != nil else { return }
            guard prepareLinkedStructureEdit(noteID: id, edit: .appearance) else { return }
            notes[index].color = color
            notes[index].customColorHex = nil
        }
    }

    func updateNoteCustomColor(id: TimecodedNote.ID, hex: String) {
        performUndoableEdit("Change Marker Color") {
            guard
                let index = notes.firstIndex(where: { $0.id == id }),
                let normalizedHex = TimecodedNote.normalizedColorHex(hex)
            else { return }

            guard notes[index].customColorHex != normalizedHex else { return }
            guard prepareLinkedStructureEdit(noteID: id, edit: .appearance) else { return }
            notes[index].customColorHex = normalizedHex
        }
    }

    func updateMarkerTime(id: TimecodedNote.ID, time: TimeInterval) {
        performUndoableEdit("Move Marker") {
            guard let index = notes.firstIndex(where: { $0.id == id && $0.isMarker }) else { return }

            notes[index].time = snappedTimelineTime(time)
            notes.sort { $0.time < $1.time }
            if notes.contains(where: { $0.id == id && $0.isTempoTimeSignatureMarker }) {
                clearNotationMeasureSelection()
                markBeatGridManual()
                applyNotationAffectingTempoMapChange()
            }
        }
    }

    func deleteNote(id: TimecodedNote.ID) {
        performUndoableEdit("Delete Marker") {
            guard prepareLinkedStructureEdit(noteID: id, edit: .delete) else { return }
            let deletesTempoMapMarker = notes.contains { $0.id == id && $0.isTempoTimeSignatureMarker }
            notes.removeAll { $0.id == id }

            if selectedRegionID == id {
                selectedRegionID = nil
            }

            if activeLoopRegionID == id {
                activeLoopRegionID = nil
                applyLoopConfiguration()
            }

            if deletesTempoMapMarker {
                clearNotationMeasureSelection()
                markBeatGridManual()
                applyNotationAffectingTempoMapChange()
            } else {
                applyTempoMapToPlaybackEngine()
            }
        }
    }

    func effectiveBeatGridSettings(at time: TimeInterval, excluding noteID: TimecodedNote.ID? = nil) -> BeatGridSettings {
        let sourceNotes = notes.filter { note in
            guard let noteID else { return true }
            return note.id != noteID
        }
        let lookupTime = max(0, time - 0.000_001)
        return TempoMap(baseSettings: beatGridSettings, markers: sourceNotes, duration: duration)
            .settings(at: lookupTime)
    }

    private func tempoMarkerPayload(
        at time: TimeInterval,
        bpm: Double,
        beatsPerBar: Int,
        beatUnit: Int?,
        setsNewFirstBeat: Bool,
        excluding noteID: TimecodedNote.ID? = nil
    ) -> TempoTimeSignatureMarkerPayload? {
        let effectiveSettings = effectiveBeatGridSettings(at: time, excluding: noteID)
        let normalizedBPM = ProjectStateNormalizer.normalizedTempo(bpm)
        let normalizedBeatsPerBar = TimeSignature.normalizedBeatsPerBar(beatsPerBar)
        let normalizedBeatUnit = TimeSignature.normalizedBeatUnit(
            beatUnit ?? effectiveSettings.timeSignature.beatUnit
        )
        let bpmChanged = normalizedBPM != nil && abs((normalizedBPM ?? 0) - (effectiveSettings.bpm ?? 0)) > 0.0001
        let signatureChanged = normalizedBeatsPerBar != effectiveSettings.timeSignature.beatsPerBar
            || normalizedBeatUnit != effectiveSettings.timeSignature.beatUnit
        let payload = TempoTimeSignatureMarkerPayload(
            bpm: bpmChanged ? normalizedBPM : nil,
            beatsPerBar: signatureChanged ? normalizedBeatsPerBar : nil,
            beatUnit: normalizedBeatUnit,
            setsNewFirstBeat: setsNewFirstBeat
        )
        return payload.hasChanges ? payload : nil
    }
}
