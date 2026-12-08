import Foundation

struct ProjectTimelineVisibleRange: Codable, Equatable {
    var start: TimeInterval
    var end: TimeInterval

    init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    init(_ range: ClosedRange<TimeInterval>) {
        self.init(start: range.lowerBound, end: range.upperBound)
    }
}

struct JammLabProject: Codable {
    static let currentFormatVersion = 16

    var musicStructureState: MusicStructureState?
    var formatVersion: Int
    var audioBookmarkData: Data
    var artifactRootBookmarkData: Data?
    var audioDisplayName: String
    var audioDuration: TimeInterval
    var mediaKind: ImportedMediaKind?
    var notes: [TimecodedNote]
    var harmonySymbols: [HarmonySymbol]
    var notationItems: [NotationMeasureItem]
    var stemTranscriptionTracks: [StemTranscriptionTrack]
    var notationPartClefs: [NotationPartID: Clef]
    var projectKeySelection: ProjectKeySelection?
    var loopStart: TimeInterval
    var loopEnd: TimeInterval
    var isLoopEnabled: Bool?
    var playbackRate: Float
    var pitchShiftSemitones: Float
    var tempoBPM: Double?
    var beatGridSettings: BeatGridSettings?
    var mainTrackVolume: Float?
    var isClickEnabled: Bool?
    var clickVolume: Float?
    var isSnapEnabled: Bool?
    var playbackMode: PlaybackMode?
    var playbackMarkerTime: TimeInterval?
    var timelineVisibleRange: ProjectTimelineVisibleRange?
    var stemState: StemProjectState?
    var isVideoWindowOpen: Bool?
    var isNotationTrackCollapsed: Bool?
    var stemNotationTrackCollapsed: [StemType: Bool]
    var stemNoteDisplayModes: [StemType: StemNoteDisplayMode]
    var visibleNotationPartIDs: Set<NotationPartID>

    init(
        formatVersion: Int = JammLabProject.currentFormatVersion,
        audioBookmarkData: Data,
        artifactRootBookmarkData: Data? = nil,
        audioDisplayName: String,
        audioDuration: TimeInterval,
        mediaKind: ImportedMediaKind? = nil,
        notes: [TimecodedNote],
        harmonySymbols: [HarmonySymbol] = [],
        notationItems: [NotationMeasureItem] = [],
        stemTranscriptionTracks: [StemTranscriptionTrack] = [],
        notationPartClefs: [NotationPartID: Clef] = [:],
        projectKeySelection: ProjectKeySelection? = nil,
        loopStart: TimeInterval,
        loopEnd: TimeInterval,
        isLoopEnabled: Bool? = nil,
        playbackRate: Float,
        pitchShiftSemitones: Float,
        tempoBPM: Double? = nil,
        beatGridSettings: BeatGridSettings? = nil,
        mainTrackVolume: Float? = nil,
        isClickEnabled: Bool? = nil,
        clickVolume: Float? = nil,
        isSnapEnabled: Bool? = nil,
        playbackMode: PlaybackMode? = nil,
        playbackMarkerTime: TimeInterval? = nil,
        timelineVisibleRange: ProjectTimelineVisibleRange? = nil,
        stemState: StemProjectState? = nil,
        isVideoWindowOpen: Bool? = nil,
        isNotationTrackCollapsed: Bool? = nil,
        stemNotationTrackCollapsed: [StemType: Bool] = [:],
        stemNoteDisplayModes: [StemType: StemNoteDisplayMode] = [:],
        visibleNotationPartIDs: Set<NotationPartID> = [.main],
        musicStructureState: MusicStructureState? = nil
    ) {
        self.musicStructureState = musicStructureState
        self.formatVersion = formatVersion
        self.audioBookmarkData = audioBookmarkData
        self.artifactRootBookmarkData = artifactRootBookmarkData
        self.audioDisplayName = audioDisplayName
        self.audioDuration = audioDuration
        self.mediaKind = mediaKind
        self.notes = notes
        self.harmonySymbols = harmonySymbols
        self.notationItems = notationItems
        self.stemTranscriptionTracks = stemTranscriptionTracks
        self.notationPartClefs = notationPartClefs
        self.projectKeySelection = projectKeySelection
        self.loopStart = loopStart
        self.loopEnd = loopEnd
        self.isLoopEnabled = isLoopEnabled
        self.playbackRate = playbackRate
        self.pitchShiftSemitones = pitchShiftSemitones
        self.tempoBPM = tempoBPM
        self.beatGridSettings = beatGridSettings
        self.mainTrackVolume = mainTrackVolume
        self.isClickEnabled = isClickEnabled
        self.clickVolume = clickVolume
        self.isSnapEnabled = isSnapEnabled
        self.playbackMode = playbackMode
        self.playbackMarkerTime = playbackMarkerTime
        self.timelineVisibleRange = timelineVisibleRange
        self.stemState = stemState
        self.isVideoWindowOpen = isVideoWindowOpen
        self.isNotationTrackCollapsed = isNotationTrackCollapsed
        self.stemNotationTrackCollapsed = stemNotationTrackCollapsed
        self.stemNoteDisplayModes = StemNoteDisplayModes.normalized(stemNoteDisplayModes)
        self.visibleNotationPartIDs = visibleNotationPartIDs
    }

    private enum CodingKeys: String, CodingKey {
        case musicStructureState
        case formatVersion
        case audioBookmarkData
        case artifactRootBookmarkData
        case audioDisplayName
        case audioDuration
        case mediaKind
        case notes
        case harmonySymbols
        case notationItems
        case stemTranscriptionTracks
        case notationPartClefs
        case projectKeySelection
        case loopStart
        case loopEnd
        case isLoopEnabled
        case playbackRate
        case pitchShiftSemitones
        case tempoBPM
        case beatGridSettings
        case mainTrackVolume
        case isClickEnabled
        case clickVolume
        case isSnapEnabled
        case playbackMode
        case playbackMarkerTime
        case timelineVisibleRange
        case stemState
        case isVideoWindowOpen
        case isNotationTrackCollapsed
        case stemNotationTrackCollapsed
        case stemNoteDisplayModes
        case visibleNotationPartIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        audioBookmarkData = try container.decode(Data.self, forKey: .audioBookmarkData)
        artifactRootBookmarkData = try container.decodeIfPresent(Data.self, forKey: .artifactRootBookmarkData)
        audioDisplayName = try container.decode(String.self, forKey: .audioDisplayName)
        audioDuration = try container.decode(TimeInterval.self, forKey: .audioDuration)
        musicStructureState = try container.decodeIfPresent(MusicStructureState.self, forKey: .musicStructureState)
        if let musicStructureState { try MusicStructureValidation.validate(musicStructureState, duration: audioDuration) }
        mediaKind = try container.decodeIfPresent(ImportedMediaKind.self, forKey: .mediaKind)
        notes = try container.decode([TimecodedNote].self, forKey: .notes)
        harmonySymbols = try container.decodeIfPresent([HarmonySymbol].self, forKey: .harmonySymbols) ?? []
        notationItems = try container.decodeIfPresent([NotationMeasureItem].self, forKey: .notationItems) ?? []
        stemTranscriptionTracks = try container.decodeIfPresent(
            [StemTranscriptionTrack].self,
            forKey: .stemTranscriptionTracks
        ) ?? []
        notationPartClefs = try container.decodeIfPresent([NotationPartID: Clef].self, forKey: .notationPartClefs) ?? [:]
        projectKeySelection = try container.decodeIfPresent(ProjectKeySelection.self, forKey: .projectKeySelection)
        loopStart = try container.decode(TimeInterval.self, forKey: .loopStart)
        loopEnd = try container.decode(TimeInterval.self, forKey: .loopEnd)
        isLoopEnabled = try container.decodeIfPresent(Bool.self, forKey: .isLoopEnabled)
        playbackRate = try container.decode(Float.self, forKey: .playbackRate)
        pitchShiftSemitones = try container.decode(Float.self, forKey: .pitchShiftSemitones)
        tempoBPM = try container.decodeIfPresent(Double.self, forKey: .tempoBPM)
        beatGridSettings = try container.decodeIfPresent(BeatGridSettings.self, forKey: .beatGridSettings)
        mainTrackVolume = try container.decodeIfPresent(Float.self, forKey: .mainTrackVolume)
        isClickEnabled = try container.decodeIfPresent(Bool.self, forKey: .isClickEnabled)
        clickVolume = try container.decodeIfPresent(Float.self, forKey: .clickVolume)
        isSnapEnabled = try container.decodeIfPresent(Bool.self, forKey: .isSnapEnabled)
        playbackMode = try container.decodeIfPresent(PlaybackMode.self, forKey: .playbackMode)
        playbackMarkerTime = try container.decodeIfPresent(TimeInterval.self, forKey: .playbackMarkerTime)
        timelineVisibleRange = try container.decodeIfPresent(ProjectTimelineVisibleRange.self, forKey: .timelineVisibleRange)
        stemState = try container.decodeIfPresent(StemProjectState.self, forKey: .stemState)
        isVideoWindowOpen = try container.decodeIfPresent(Bool.self, forKey: .isVideoWindowOpen)
        isNotationTrackCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isNotationTrackCollapsed)
        stemNotationTrackCollapsed = try container.decodeIfPresent([StemType: Bool].self, forKey: .stemNotationTrackCollapsed) ?? [:]
        stemNoteDisplayModes = StemNoteDisplayModes.normalized(
            try container.decodeIfPresent([StemType: StemNoteDisplayMode].self, forKey: .stemNoteDisplayModes) ?? [:]
        )
        visibleNotationPartIDs = try container.decodeIfPresent(Set<NotationPartID>.self, forKey: .visibleNotationPartIDs) ?? [.main]
        notes = try MusicStructureRegions.projectedNotes(notes, state: musicStructureState, duration: audioDuration)
    }

    func encode(to encoder: Encoder) throws {
        if let musicStructureState { try MusicStructureValidation.validate(musicStructureState, duration: audioDuration) }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(musicStructureState, forKey: .musicStructureState)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(audioBookmarkData, forKey: .audioBookmarkData)
        try container.encodeIfPresent(artifactRootBookmarkData, forKey: .artifactRootBookmarkData)
        try container.encode(audioDisplayName, forKey: .audioDisplayName)
        try container.encode(audioDuration, forKey: .audioDuration)
        try container.encodeIfPresent(mediaKind, forKey: .mediaKind)
        let projectedNotes = try MusicStructureRegions.projectedNotes(notes, state: musicStructureState, duration: audioDuration)
        try container.encode(projectedNotes, forKey: .notes)
        try container.encode(harmonySymbols, forKey: .harmonySymbols)
        try container.encode(notationItems, forKey: .notationItems)
        try container.encode(stemTranscriptionTracks, forKey: .stemTranscriptionTracks)
        try container.encode(notationPartClefs, forKey: .notationPartClefs)
        try container.encodeIfPresent(projectKeySelection, forKey: .projectKeySelection)
        try container.encode(loopStart, forKey: .loopStart)
        try container.encode(loopEnd, forKey: .loopEnd)
        try container.encodeIfPresent(isLoopEnabled, forKey: .isLoopEnabled)
        try container.encode(playbackRate, forKey: .playbackRate)
        try container.encode(pitchShiftSemitones, forKey: .pitchShiftSemitones)
        try container.encodeIfPresent(tempoBPM, forKey: .tempoBPM)
        try container.encodeIfPresent(beatGridSettings, forKey: .beatGridSettings)
        try container.encodeIfPresent(mainTrackVolume, forKey: .mainTrackVolume)
        try container.encodeIfPresent(isClickEnabled, forKey: .isClickEnabled)
        try container.encodeIfPresent(clickVolume, forKey: .clickVolume)
        try container.encodeIfPresent(isSnapEnabled, forKey: .isSnapEnabled)
        try container.encodeIfPresent(playbackMode, forKey: .playbackMode)
        try container.encodeIfPresent(playbackMarkerTime, forKey: .playbackMarkerTime)
        try container.encodeIfPresent(timelineVisibleRange, forKey: .timelineVisibleRange)
        try container.encodeIfPresent(stemState, forKey: .stemState)
        try container.encodeIfPresent(isVideoWindowOpen, forKey: .isVideoWindowOpen)
        try container.encodeIfPresent(isNotationTrackCollapsed, forKey: .isNotationTrackCollapsed)
        try container.encode(stemNotationTrackCollapsed, forKey: .stemNotationTrackCollapsed)
        try container.encode(StemNoteDisplayModes.normalized(stemNoteDisplayModes), forKey: .stemNoteDisplayModes)
        try container.encode(visibleNotationPartIDs, forKey: .visibleNotationPartIDs)
    }

    func resolvedMediaURL() throws -> URL {
        var isStale = false
        return try URL(
            resolvingBookmarkData: audioBookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    func resolvedArtifactRootURL() throws -> URL? {
        guard let artifactRootBookmarkData else { return nil }
        var isStale = false
        return try URL(
            resolvingBookmarkData: artifactRootBookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }
}
