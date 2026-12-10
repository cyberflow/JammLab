import Foundation

extension AudioPlayerViewModel {
    var tempoMap: TempoMap {
        var markers = notes
        if let edit = tempoEdit, let id = edit.markerID, let bpm = edit.previewBPM,
           let index = markers.firstIndex(where: { $0.id == id }) {
            markers[index].metadata?[TempoTimeSignatureMarkerPayload.bpmKey] = String(bpm)
        }
        return TempoMap(baseSettings: beatGridSettings, markers: markers, duration: duration)
    }

    var indicatedTempo: Double {
        if let edit = tempoEdit {
            return edit.previewBPM ?? AppDefaults.defaultTempoBPM
        }
        return tempoMap.settings(at: currentTime).bpm ?? AppDefaults.defaultTempoBPM
    }

    var transportPositionText: String {
        TransportPositionDisplay.make(time: currentTime, tempoMap: tempoMap).displayText
    }

    func applyTempoMapToPlaybackEngine() {
        playbackEngine.setClickSettings(beatGridSettings)
        playbackEngine.setTempoMap(tempoMap)
    }

    func applyNotationAffectingTempoMapChange() {
        applyTempoMapToPlaybackEngine()
        sanitizeNotationTieRelationships()
    }

    func markBeatGridManual() {
        beatGridSettings.rhythmSource = .manual
        shouldAcceptAnalyzedTempo = false
    }

    func setTempoEditing(_ editing: Bool) {
        if editing {
            let segment = tempoMap.segment(at: currentTime)
            tempoEdit = TempoEdit(tempo: tempoBPM, gridBPM: beatGridSettings.bpm,
                                           markerID: segment?.tempoMarkerID, previewBPM: segment?.settings.bpm)
            return
        }
        guard let start = tempoEdit else { return }
        tempoEdit = nil
        if let id = start.markerID {
            if let bpm = start.previewBPM { commitMarkerTempo(bpm, id: id) }
            return
        }
        let finalTempo = tempoBPM
        tempoBPM = start.tempo
        beatGridSettings.bpm = start.gridBPM
        if let finalTempo, finalTempo != (start.tempo ?? AppDefaults.defaultTempoBPM) {
            commitBaseTempo(finalTempo)
        } else {
            applyTempoMapToPlaybackEngine()
        }
    }

    func setTempoBPM(_ bpm: Double) {
        if let edit = tempoEdit {
            tempoEdit?.previewBPM = ProjectStateNormalizer.normalizedTempo(bpm)
            if edit.markerID == nil { synchronizeTempoBPM(bpm) }
            applyTempoMapToPlaybackEngine()
            return
        }
        if let id = tempoMap.segment(at: currentTime)?.tempoMarkerID {
            commitMarkerTempo(bpm, id: id)
            return
        }
        commitBaseTempo(bpm)
    }

    private func commitMarkerTempo(_ bpm: Double, id: TimecodedNote.ID) {
        guard let index = notes.firstIndex(where: { $0.id == id }),
              var payload = notes[index].tempoTimeSignaturePayload,
              let normalized = ProjectStateNormalizer.normalizedTempo(bpm),
              normalized != payload.bpm else { return }
        performUndoableEdit("Change Tempo") {
            payload.bpm = normalized
            notes[index].metadata?[TempoTimeSignatureMarkerPayload.bpmKey] = payload.metadata[TempoTimeSignatureMarkerPayload.bpmKey]
            notes[index].title = payload.title
            markBeatGridManual()
            clearNotationMeasureSelection()
            applyNotationAffectingTempoMapChange()
        }
    }

    private func commitBaseTempo(_ bpm: Double) {
        performUndoableEdit("Change Tempo") {
            synchronizeTempoBPM(bpm)
            beatGridSettings.lastChangedAt = Date()
            markBeatGridManual()
            clearNotationMeasureSelection()
            applyNotationAffectingTempoMapChange()
        }
    }

    func synchronizeTempoBPM(_ bpm: Double?) {
        let normalizedTempo = ProjectStateNormalizer.normalizedTempo(bpm)
        tempoBPM = normalizedTempo
        beatGridSettings.bpm = normalizedTempo
    }

    func setTimeSignature(beatsPerBar: Int, beatUnit: Int) {
        performUndoableEdit("Change Time Signature") {
            beatGridSettings.timeSignature = TimeSignature(beatsPerBar: beatsPerBar, beatUnit: beatUnit)
            beatGridSettings.lastChangedAt = Date()
            markBeatGridManual()
            clearNotationMeasureSelection()
            applyNotationAffectingTempoMapChange()
        }
    }

    func setCurrentTimeAsBeatOne() {
        performUndoableEdit("Set Beat 1") {
            clearNotationMeasureSelection()
            setFirstBeatTime(currentTime, source: .manual)
        }
    }

    func resetBeatGridAlignment() {
        performUndoableEdit("Reset Beat Grid") {
            clearNotationMeasureSelection()
            setFirstBeatTime(beatGridSettings.automaticFirstBeatTime, source: .automatic)
        }
    }

    func nudgeBeatGrid(by delta: TimeInterval) {
        performUndoableEdit("Nudge Beat Grid") {
            clearNotationMeasureSelection()
            setFirstBeatTime(beatGridSettings.firstBeatTime + delta, source: .manual)
        }
    }


    func toggleSnap() {
        performUndoableEdit("Toggle Snap") {
            isSnapEnabled.toggle()
        }
    }

    func zoomInTimeline() {
        let range = timelineViewport
            .zoomed(to: currentTimelineWindowLength * 0.5, centeredAt: preferredZoomCenter)
            .clampedRange
        setUserTimelineVisibleRange(range)
    }

    func zoomOutTimeline() {
        let range = timelineViewport
            .zoomed(to: currentTimelineWindowLength * 2, centeredAt: preferredZoomCenter)
            .clampedRange
        setUserTimelineVisibleRange(range)
    }

    func setTimelineVisibleRange(_ range: ClosedRange<TimeInterval>) {
        setUserTimelineVisibleRange(TimelineViewport(duration: duration, visibleRange: range).clampedRange)
    }

    func panTimelineLeft() {
        panTimeline(by: -currentTimelineWindowLength * 0.35)
    }

    func panTimelineRight() {
        panTimeline(by: currentTimelineWindowLength * 0.35)
    }

    func handleTimelineScroll(deltaX: Double, deltaY: Double, anchorTime: TimeInterval?) {
        guard duration > 0 else { return }

        if abs(deltaY) > 0.01 {
            let zoomFactor = min(1.18, max(0.84, exp(-deltaY * 0.012)))
            let range = timelineViewport
                .zoomed(to: currentTimelineWindowLength * zoomFactor, anchoredAt: anchorTime ?? preferredZoomCenter)
                .clampedRange
            setUserTimelineVisibleRange(range)
        }

        if abs(deltaX) > 0.01 {
            let visibleLength = min(currentTimelineWindowLength, duration)
            let panDelta = deltaX * visibleLength * 0.0025
            panTimeline(by: panDelta)
        }
    }

    func setFirstBeatTime(_ time: TimeInterval, source: BeatGridAlignmentSource) {
        guard duration > 0 else { return }

        beatGridSettings.firstBeatTime = max(0, min(time, duration))
        if source == .manual { markBeatGridManual() }
        beatGridSettings.alignmentSource = source
        beatGridSettings.lastChangedAt = Date()
        applyNotationAffectingTempoMapChange()
    }

    func snappedTimelineTime(_ time: TimeInterval) -> TimeInterval {
        let clampedTime = max(0, min(time, duration))
        guard
            isSnapEnabled,
            let snappedTime = BeatGridCalculator().nearestBeatTime(
                to: clampedTime,
                tempoMap: tempoMap
            )
        else {
            return clampedTime
        }

        return snappedTime
    }

    var activeRangeMinimumLength: TimeInterval {
        guard
            isSnapEnabled,
            let beatDuration = beatGridSettings.beatDuration,
            beatDuration > 0
        else {
            return LoopRegion.minimumLength
        }

        return beatDuration
    }

    var currentTimelineWindowLength: TimeInterval {
        max(timelineViewport.visibleDuration, timelineViewport.minimumWindowLength)
    }

    var preferredZoomCenter: TimeInterval {
        if currentTime >= timelineVisibleRange.lowerBound, currentTime <= timelineVisibleRange.upperBound {
            return currentTime
        }

        return (timelineVisibleRange.lowerBound + timelineVisibleRange.upperBound) / 2
    }

    func panTimeline(by delta: TimeInterval) {
        setUserTimelineVisibleRange(timelineViewport.panned(by: delta).clampedRange)
    }

    var timelineViewport: TimelineViewport {
        TimelineViewport(duration: duration, visibleRange: timelineVisibleRange)
    }

    func setUserTimelineVisibleRange(_ range: ClosedRange<TimeInterval>) {
        let normalizedRange = ProjectStateNormalizer.normalizedTimelineVisibleRange(range, duration: duration)
        timelineVisibleRange = normalizedRange
        userTimelineVisibleRange = normalizedRange
        refreshProjectModifiedState()
    }
}
