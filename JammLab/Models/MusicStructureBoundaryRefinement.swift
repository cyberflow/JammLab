import Foundation

/// Conservative alignment to the project's beat grid, not an audio-quality estimator.
enum MusicStructureBoundaryRefinement {
    static let maximumShiftSeconds: TimeInterval = 0.25
    static let maximumShiftInBeats = 0.25

    static func refine(_ state: MusicStructureState, tempoMap: TempoMap) throws -> MusicStructureState {
        try MusicStructureValidation.validate(state, duration: tempoMap.duration)
        guard var structure = state.effectiveStructure, !structure.sections.isEmpty else { return state }
        let boundaries = Set(structure.sections.flatMap { [$0.startTime, $0.endTime] }).sorted()
        let protected = Set(structure.sections.filter { $0.origin != .automatic }
            .flatMap { [$0.startTime, $0.endTime] })
        var proposals = boundaries
        for index in boundaries.indices {
            let time = boundaries[index]
            guard time > 0, time < tempoMap.duration, !protected.contains(time),
                  let beat = tempoMap.settings(at: time).beatDuration, beat.isFinite, beat > 0 else { continue }
            let limit = min(maximumShiftSeconds, maximumShiftInBeats * beat)
            // Enumerate actual beats; nearestBeatTime intentionally clamps to audio
            // endpoints for dragging, which would fabricate candidates here.
            let candidates = BeatGridCalculator().markers(
                tempoMap: tempoMap,
                visibleStartTime: max(0, time - limit).nextDown,
                visibleEndTime: min(tempoMap.duration, time + limit).nextUp
            ).map(\.time).filter { $0 > 0 && $0 < tempoMap.duration && abs($0 - time) <= limit }
            guard let target = candidates.min(by: {
                let lhs = abs($0 - time), rhs = abs($1 - time)
                return lhs == rhs ? $0 < $1 : lhs < rhs
            }) else { continue }
            // Never leap across an existing distinct boundary, even if it also moves.
            guard index == 0 || target > boundaries[index - 1],
                  index == boundaries.count - 1 || target < boundaries[index + 1] else { continue }
            proposals[index] = target
        }
        // Shared endpoints are one node. Distinct nodes must remain strictly ordered:
        // two nearby boundaries may otherwise both snap to the very same beat.
        while true {
            var rejected = Set<Int>()
            for index in proposals.indices.dropFirst() where proposals[index - 1] >= proposals[index] {
                if proposals[index - 1] != boundaries[index - 1] { rejected.insert(index - 1) }
                if proposals[index] != boundaries[index] { rejected.insert(index) }
            }
            guard !rejected.isEmpty else { break }
            for index in rejected { proposals[index] = boundaries[index] }
        }
        let mapping = Dictionary(uniqueKeysWithValues: zip(boundaries, proposals))
        var changed = false
        for index in structure.sections.indices {
            let original = structure.sections[index]
            let start = mapping[original.startTime] ?? original.startTime
            let end = mapping[original.endTime] ?? original.endTime
            if start != original.startTime || end != original.endTime {
                structure.sections[index].startTime = start
                structure.sections[index].endTime = end
                structure.sections[index].confidence = nil
                structure.sections[index].structuralGroupID = nil
                structure.sections[index].structuralVariant = nil
                changed = true
            }
        }
        guard changed else { return state }
        structure.removeUnusedGroups()
        var result = state
        result.editedStructure = structure
        try MusicStructureValidation.validate(result, duration: tempoMap.duration)
        return result
    }
}
