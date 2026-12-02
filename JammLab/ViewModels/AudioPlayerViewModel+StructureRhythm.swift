import Foundation

extension AudioPlayerViewModel {
    var canApplyStructureRhythm: Bool {
        canImportMusicStructure
            && musicStructureState?.detectedRhythm?.gridSettings(replacing: beatGridSettings, duration: duration) != nil
    }

    var structureRhythmSummary: String? {
        guard let rhythm = musicStructureState?.detectedRhythm else { return nil }
        return rhythmDescription(rhythm)
    }

    private func rhythmDescription(_ rhythm: StructureRhythm) -> String {
        let detected = rhythm.bpm.map { String(format: "%.1f beats/min", $0) } ?? "unavailable"
        let downbeat = rhythm.downbeats?.first.map { String(format: "%.3f s", $0) } ?? "unavailable"
        let active = beatGridSettings.bpm.map { String(format: "%.1f quarter-note BPM", $0) } ?? "unavailable"
        let source = beatGridSettings.rhythmSource?.displayName ?? "Unknown"
        let comparison: String
        if let proposed = rhythm.gridSettings(replacing: beatGridSettings, duration: duration) {
            comparison = rhythmGridMatches(proposed) ? "Grid matches detected rhythm." : "Grid differs from detected rhythm."
        } else {
            comparison = "Rhythm unavailable for application: needs BPM in the supported range and a downbeat before audio end."
        }
        return """
        Structure: \(detected), first downbeat \(downbeat).
        Grid: \(active), beat 1 \(String(format: "%.3f s", beatGridSettings.firstBeatTime)), \(beatGridSettings.timeSignature.displayText); source: \(source).
        \(comparison)
        """
    }

    private func rhythmGridMatches(_ proposed: BeatGridSettings) -> Bool {
        beatGridSettings.bpm == proposed.bpm
            && abs(beatGridSettings.firstBeatTime - proposed.firstBeatTime) < 0.000001
            && !notes.contains(where: \.isTempoTimeSignatureMarker)
    }

    /// Does not mutate state. Modal event processing can reenter the app, so all
    /// authoritative inputs are checked again before returning the user's decision.
    func resolveStructureRhythm(_ rhythm: StructureRhythm?) throws -> BeatGridSettings? {
        guard let rhythm, let proposed = rhythm.gridSettings(replacing: beatGridSettings, duration: duration) else { return nil }
        let hasMarkers = notes.contains(where: \.isTempoTimeSignatureMarker)
        let conflict = hasMarkers || (!rhythmGridMatches(proposed)
            && (beatGridSettings.rhythmSource != .approximateAnalysis || beatGridSettings.alignmentSource == .manual))
        guard conflict else { return proposed }
        let lifecycle = structureLifecycleID
        let structure = musicStructureState
        let grid = beatGridSettings
        let markers = notes.filter(\.isTempoTimeSignatureMarker)
        let accepted = confirmStructureRhythmReplacement(
            rhythmDescription(rhythm) + "\n\nApply replaces the current grid and removes all \(markers.count) tempo, time-signature and beat-anchor markers. The base meter is preserved. Undo restores the previous state."
        )
        try Task.checkCancellation()
        guard lifecycle == structureLifecycleID, structure == musicStructureState,
              grid == beatGridSettings, markers == notes.filter(\.isTempoTimeSignatureMarker) else {
            throw StructureAnalysisImportError.rhythmDecisionStale
        }
        return accepted ? proposed : nil
    }

    /// Must be called inside the same undo transaction as structure publication.
    func applyStructureRhythmSettings(_ settings: BeatGridSettings) {
        notes.removeAll(where: \.isTempoTimeSignatureMarker)
        beatGridSettings = settings
        beatGridSettings.lastChangedAt = Date()
        synchronizeTempoBPM(settings.bpm)
        shouldAcceptAnalyzedTempo = false
        clearNotationMeasureSelection()
        applyNotationAffectingTempoMapChange()
        playbackEngine.setClickEnabled(isClickEnabled && beatGridSettings.bpm != nil)
    }

    func applyDetectedStructureRhythm() {
        guard canApplyStructureRhythm, let rhythm = musicStructureState?.detectedRhythm else { return }
        do {
            let settings = try resolveStructureRhythm(rhythm)
            shouldAcceptAnalyzedTempo = false
            guard let settings else { return }
            guard !rhythmGridMatches(settings) || beatGridSettings.rhythmSource != .structureAnalysis
                    || beatGridSettings.automaticFirstBeatTime != settings.automaticFirstBeatTime else { return }
            performUndoableEdit("Apply Structure Rhythm") { applyStructureRhythmSettings(settings) }
        } catch {
            errorMessage = "Could not apply structure rhythm: \(error.localizedDescription)"
        }
    }
}
