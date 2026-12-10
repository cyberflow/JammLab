import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var viewModel: AudioPlayerViewModel
    @State var structureRegionEditSession: StructureRegionEditSession?
    @State var isEditingMarker = false
    @State var editingMarkerID: TimecodedNote.ID?
    @State var editingMarkerTitle = ""
    @State var isEditingTempoTimeSignatureMarker = false
    @State var editingTempoTimeSignatureMarkerID: TimecodedNote.ID?
    @State var editingTempoTimeSignatureMarkerTime: TimeInterval = 0
    @State var editingTempoTimeSignatureBPM: Double = AppDefaults.defaultTempoBPM
    @State var editingTempoTimeSignatureBeatsPerBar: Double = Double(TimeSignature.fourFour.beatsPerBar)
    @State var editingTempoTimeSignatureBeatUnit: Double = Double(TimeSignature.fourFour.beatUnit)
    @State var editingTempoTimeSignatureSetsNewFirstBeat = false
    @State var notesFilter: NotesFilter = .notes
    @State var notationProjectionCache = NotationProjectionCache()
    @State var stemMIDIPageStartTimes: [StemType: TimeInterval] = [:]
    @Environment(\.appColors) var appColors
    @Environment(\.openWindow) var openWindow
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            topToolbar

            Divider()

            scrollableWorkspaceContent
                .background(appColors.appBackground)
        }
        .background(WindowTitleUpdater(title: viewModel.windowTitle))
        .background(
            WindowMinimumSizeEnforcer(
                contentSize: CGSize(
                    width: AppTheme.Window.minWidth,
                    height: AppTheme.Window.minHeight
                )
            )
        )
        .background(WindowCloseGuard())
        .background(
            AppHotkeyMonitorView(
                allowedHotkeys: allowedHotkeys,
                onHotkeyShouldConsume: handleHotkey
            )
        )
        .onAppear {
            viewModel.undoManager = undoManager
            viewModel.startPlaybackClock()
            clearKeyboardFocus()
        }
        .onDisappear {
            viewModel.stopPlaybackClock()
            stemMIDIPageStartTimes.removeAll()
        }
        .onChange(of: viewModel.playbackState) { _, playbackState in
            if playbackState == .playing {
                stemMIDIPageStartTimes.removeAll()
            }
        }
        .onChange(of: viewModel.playbackMarkerTime) { _, _ in
            stemMIDIPageStartTimes.removeAll()
        }
        .onChange(of: viewModel.importedFile?.sourceMediaURL) { _, _ in
            stemMIDIPageStartTimes.removeAll()
            viewModel.cancelPendingStemTranscriptionOverwrite()
        }
        .onChange(of: viewModel.currentProjectURL) { _, _ in
            stemMIDIPageStartTimes.removeAll()
            viewModel.cancelPendingStemTranscriptionOverwrite()
        }
        .sheet(item: $structureRegionEditSession) { session in
            StructureRegionEditor(session: session, onSave: { properties, include, operation in
                try viewModel.commitStructureRegionEditing(session, properties: properties,
                                                           includeInStructure: include, operation: operation)
                structureRegionEditSession = nil
            }, onCancel: { structureRegionEditSession = nil })
        }
        .sheet(isPresented: $isEditingMarker) {
            RenameNoteDialog(
                title: "Edit Note",
                text: $editingMarkerTitle,
                onCancel: cancelMarkerEditing,
                onSave: saveMarkerEditing
            )
        }
        .sheet(isPresented: $isEditingTempoTimeSignatureMarker) {
            TempoTimeSignatureMarkerDialog(
                bpm: $editingTempoTimeSignatureBPM,
                beatsPerBar: $editingTempoTimeSignatureBeatsPerBar,
                beatUnit: $editingTempoTimeSignatureBeatUnit,
                setsNewFirstBeat: $editingTempoTimeSignatureSetsNewFirstBeat,
                onCancel: cancelTempoTimeSignatureMarkerEditing,
                onSet: saveTempoTimeSignatureMarkerEditing
            )
        }
        .sheet(isPresented: errorAlertBinding) {
            ErrorDialogView(message: viewModel.errorMessage ?? "") {
                viewModel.clearError()
            }
        }
        .confirmationDialog(
            "Replace \(viewModel.pendingStemTranscriptionOverwrite?.stemType.title ?? "stem") notation?",
            isPresented: pendingStemTranscriptionOverwriteBinding,
            titleVisibility: .visible
        ) {
            Button("Replace Existing Notes", role: .destructive) {
                viewModel.confirmPendingStemTranscriptionOverwrite()
            }
            Button("Cancel", role: .cancel) {
                viewModel.cancelPendingStemTranscriptionOverwrite()
            }
        } message: {
            Text("All existing notes and rests on this stem will be deleted and replaced by the new transcription.")
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.clearError()
                }
            }
        )
    }

    private var pendingStemTranscriptionOverwriteBinding: Binding<Bool> {
        Binding(
            get: { viewModel.pendingStemTranscriptionOverwrite != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.cancelPendingStemTranscriptionOverwrite()
                }
            }
        )
    }

    private func cancelMarkerEditing() {
        isEditingMarker = false
        editingMarkerID = nil
        editingMarkerTitle = ""
    }

    private func saveMarkerEditing() {
        if let editingMarkerID {
            viewModel.updateNoteTitle(id: editingMarkerID, title: editingMarkerTitle)
        }

        cancelMarkerEditing()
    }

    private func cancelTempoTimeSignatureMarkerEditing() {
        isEditingTempoTimeSignatureMarker = false
        editingTempoTimeSignatureMarkerID = nil
        editingTempoTimeSignatureMarkerTime = 0
        editingTempoTimeSignatureBPM = AppDefaults.defaultTempoBPM
        editingTempoTimeSignatureBeatsPerBar = Double(TimeSignature.fourFour.beatsPerBar)
        editingTempoTimeSignatureBeatUnit = Double(TimeSignature.fourFour.beatUnit)
        editingTempoTimeSignatureSetsNewFirstBeat = false
    }

    private func saveTempoTimeSignatureMarkerEditing() {
        if let editingTempoTimeSignatureMarkerID {
            viewModel.updateTempoTimeSignatureMarker(
                id: editingTempoTimeSignatureMarkerID,
                bpm: editingTempoTimeSignatureBPM,
                beatsPerBar: Int(editingTempoTimeSignatureBeatsPerBar.rounded()),
                beatUnit: Int(editingTempoTimeSignatureBeatUnit.rounded()),
                setsNewFirstBeat: editingTempoTimeSignatureSetsNewFirstBeat
            )
        } else {
            viewModel.addTempoTimeSignatureMarker(
                at: editingTempoTimeSignatureMarkerTime,
                bpm: editingTempoTimeSignatureBPM,
                beatsPerBar: Int(editingTempoTimeSignatureBeatsPerBar.rounded()),
                beatUnit: Int(editingTempoTimeSignatureBeatUnit.rounded()),
                setsNewFirstBeat: editingTempoTimeSignatureSetsNewFirstBeat
            )
        }

        cancelTempoTimeSignatureMarkerEditing()
    }

    private var topToolbar: some View {
        TopToolbarView(
            tempoValue: viewModel.tempoBPM ?? AppDefaults.defaultTempoBPM,
            isTempoEditable: viewModel.importedFile != nil,
            timeSignature: viewModel.beatGridSettings.timeSignature,
            keySelection: viewModel.projectKeySelection,
            keyControlsEnabled: viewModel.importedFile != nil,
            canUseBeatTools: viewModel.canPlay && viewModel.tempoBPM != nil,
            isClickEnabled: viewModel.isClickEnabled,
            clickVolume: viewModel.clickVolume,
            clickVolumeText: viewModel.clickVolumeText,
            isSnapEnabled: viewModel.isSnapEnabled,
            hasAudio: viewModel.importedFile != nil,
            playbackMode: viewModel.playbackMode,
            canUseStemsPlayback: viewModel.canUseStemsPlayback,
            stemSeparationState: viewModel.stemSeparationState,
            onTempoDragEditingChanged: viewModel.setTempoDragEditing,
            onTempoChanged: { viewModel.setTempoBPM($0) },
            onTimeSignatureChanged: { viewModel.setTimeSignature(beatsPerBar: $0, beatUnit: $1) },
            onKeySelectionChanged: { viewModel.setProjectKeySelection($0) },
            onClickToggle: { viewModel.toggleClick() },
            onClickVolumeChanged: { viewModel.setClickVolume($0) },
            onPopoverDismiss: { clearKeyboardFocus() },
            onOpenTuner: { openWindow(id: "tuner") },
            onSnapToggle: { viewModel.toggleSnap() },
            onPlaybackModeChanged: { viewModel.setPlaybackMode($0) },
            onSeparateStems: { viewModel.separateStems(method: $0) },
            onCancelStemSeparation: { viewModel.cancelStemSeparation() },
            canSetBeatOne: viewModel.canPlay && viewModel.tempoBPM != nil,
            canResetBeatGrid: viewModel.canPlay && viewModel.beatGridSettings.isManuallyAligned,
            onSetBeatOne: { viewModel.setCurrentTimeAsBeatOne() },
            onResetBeatGrid: { viewModel.resetBeatGridAlignment() },
            onNudgeBeatGrid: { viewModel.nudgeBeatGrid(by: $0) }
        )
    }

    func clearKeyboardFocus() {
        DispatchQueue.main.async {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    private var allowedHotkeys: Set<AppHotkey> {
        var hotkeys = Set(AppHotkey.allCases)
        if !viewModel.canCopySelectedNotationMeasure {
            hotkeys.remove(.copyMeasure)
        }
        if !viewModel.canPasteNotationMeasureClipboard {
            hotkeys.remove(.pasteMeasure)
        }
        if !viewModel.hasSelectedNotationMeasures && !viewModel.isNotationEntryModeEnabled {
            hotkeys.remove(.clearNotationMeasureSelection)
        }
        if !viewModel.canEditHarmonyAtSelectedNotationItem {
            hotkeys.remove(.editHarmonyAtSelectedNotationItem)
        }
        if !viewModel.canChangeNotationDuration {
            hotkeys.subtract(AppHotkey.notationDurationEditingHotkeys)
        }
        if !viewModel.isTieCommandInScope {
            hotkeys.remove(.addTiedNotationNote)
        }
        if !viewModel.canChangeSelectedNotationNotePitch(byStaffPositionDelta: -1) {
            hotkeys.remove(.moveSelectedNotationNotePitchUp)
        }
        if !viewModel.canChangeSelectedNotationNotePitch(byStaffPositionDelta: 1) {
            hotkeys.remove(.moveSelectedNotationNotePitchDown)
        }
        return hotkeys
    }

    @discardableResult
    private func handleHotkey(_ hotkey: AppHotkey) -> Bool {
        // AppHotkey is the single source of truth for handled shortcuts.
        // Add new hotkeys there first so Help > Keyboard Shortcuts updates
        // together with this dispatch switch.
        switch hotkey {
        case .playPause:
            viewModel.togglePlayStop()
            return true
        case .toggleLoop:
            viewModel.toggleLooping()
            return true
        case .setLoopStart:
            viewModel.setLoopStartAtCurrentTime()
            return true
        case .setLoopEnd:
            viewModel.setLoopEndAtCurrentTime()
            return true
        case .addNote:
            viewModel.addNoteAtCurrentTime()
            return true
        case .addTempoTimeSignatureMarker:
            beginAddingTempoTimeSignatureMarker(at: viewModel.currentTime)
            return true
        case .setBeatOne:
            viewModel.setCurrentTimeAsBeatOne()
            return true
        case .toggleClick:
            viewModel.toggleClick()
            return true
        case .toggleSnap:
            viewModel.toggleSnap()
            return true
        case .togglePlaybackMode:
            viewModel.togglePlaybackMode()
            return true
        case .toggleVideoWindow:
            viewModel.toggleVideoWindow()
            return true
        case .copyMeasure:
            return viewModel.copySelectedNotationMeasure()
        case .pasteMeasure:
            return viewModel.pasteNotationMeasureClipboard()
        case .clearNotationMeasureSelection:
            if viewModel.isNotationEntryModeEnabled {
                viewModel.clearNotationEntryMode()
            } else {
                viewModel.clearNotationMeasureSelection()
            }
            return true
        case .editHarmonyAtSelectedNotationItem:
            return viewModel.requestEditSelectedNotationItem()
        case .toggleNotationNoteEntryMode:
            viewModel.toggleNotationNoteEntryMode()
            return true
        case .moveSelectedNotationNotePitchUp:
            return viewModel.changeSelectedNotationNotePitch(byStaffPositionDelta: -1)
        case .moveSelectedNotationNotePitchDown:
            return viewModel.changeSelectedNotationNotePitch(byStaffPositionDelta: 1)
        case .setNotationDurationSixteenth,
                .setNotationDurationEighth,
                .setNotationDurationQuarter,
                .setNotationDurationHalf,
                .setNotationDurationWhole:
            guard let denominator = hotkey.notationDurationDenominator else { return false }
            viewModel.setNotationDurationDenominator(denominator)
            return true
        case .toggleNotationDurationDot:
            return viewModel.toggleNotationDurationDot()
        case .addTiedNotationNote:
            return viewModel.handleAddTiedNotationNoteCommand()
        case .setNotationAccidentalFlat,
                .setNotationAccidentalNatural,
                .setNotationAccidentalSharp:
            guard let accidental = hotkey.notationAccidental else { return false }
            return viewModel.handleNotationAccidentalCommand(accidental)
        }
    }

    func handleMediaDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }

        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?

            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let itemURL = item as? URL {
                url = itemURL
            } else {
                url = nil
            }

            guard let url else { return }

            Task { @MainActor in
                await viewModel.importAudio(from: url)
            }
        }

        return true
    }
}

private struct ErrorDialogView: View {
    let message: String
    let onDismiss: () -> Void
    @Environment(\.appColors) private var appColors

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xl) {
            Text("Error")
                .font(.headline)
                .foregroundStyle(appColors.primaryText)

            ScrollView {
                Text(message)
                    .font(AppTheme.Typography.captionMonospaced)
                    .foregroundStyle(appColors.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AppTheme.Spacing.md)
            }
            .frame(minHeight: 160, maxHeight: 340)
            .background(appColors.controlBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.medium))

            HStack {
                Spacer()
                Button("OK") {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(AppTheme.Spacing.panelPadding)
        .frame(width: 680)
        .background(appColors.panelBackground)
    }
}

#Preview {
    ContentView(viewModel: AudioPlayerViewModel())
}
