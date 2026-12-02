import AppKit
import SwiftUI

enum AppWindowID {
    static let notation = "notation"
}

@main
struct JammLabApp: App {
    @NSApplicationDelegateAdaptor(JammLabAppDelegate.self) private var appDelegate
    @StateObject private var settingsStore: AppSettingsStore
    @StateObject private var viewModel: AudioPlayerViewModel
    @StateObject private var updateCoordinator: AppUpdateCoordinator
    @StateObject private var recentProjectsStore = RecentProjectsStore.shared

    init() {
        let settingsStore = AppSettingsStore()
        _settingsStore = StateObject(wrappedValue: settingsStore)
        _viewModel = StateObject(wrappedValue: AudioPlayerViewModel(appSettingsStore: settingsStore))
        _updateCoordinator = StateObject(wrappedValue: AppUpdateCoordinator.live())
    }

    var body: some Scene {
        WindowGroup("JammLab", id: "main") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: AppTheme.Window.minWidth, minHeight: AppTheme.Window.minHeight)
                .environment(\.appColors, AppThemeColors(palette: settingsStore.colorPalette))
                .appUpdateCheckHost(coordinator: updateCoordinator)
                .onAppear {
                    appDelegate.viewModel = viewModel
                }
        }
        .windowStyle(.titleBar)
        .windowResizability(.contentMinSize)
        .commands {
            JammLabCommands(
                viewModel: viewModel,
                recentProjectsStore: recentProjectsStore
            )
        }

        WindowGroup("Keyboard Shortcuts", id: "hotkeys-help") {
            HotkeysHelpView()
                .environment(\.appColors, AppThemeColors(palette: settingsStore.colorPalette))
        }
        .windowResizability(.contentSize)

        WindowGroup("Tuner", id: "tuner") {
            TunerView(settingsStore: settingsStore)
                .environment(\.appColors, AppThemeColors(palette: settingsStore.colorPalette))
        }
        .windowResizability(.contentSize)

        Window("Notation", id: AppWindowID.notation) {
            NotationWindowView(viewModel: viewModel)
                .environment(\.appColors, AppThemeColors(palette: settingsStore.colorPalette))
        }
        .defaultSize(width: AppTheme.Window.notationWidth, height: AppTheme.Window.notationHeight)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(settingsStore: settingsStore)
                .environment(\.appColors, AppThemeColors(palette: settingsStore.colorPalette))
        }
    }
}

struct JammLabCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var viewModel: AudioPlayerViewModel
    @ObservedObject var recentProjectsStore: RecentProjectsStore

    var body: some Commands {
        fileCommands
        editCommands
        windowCommands
        toolsCommands
        helpCommands
    }

    private var fileCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project") {
                viewModel.newProject()
            }
            .keyboardShortcut("n", modifiers: [.command])

            Divider()

            Button("Open Project...") {
                Task {
                    await viewModel.openProject()
                }
            }
            .keyboardShortcut("o", modifiers: [.command])

            Button("Import New File...") {
                Task {
                    await viewModel.importAudio()
                }
            }

            Button("Analyze Music Structure") {
                viewModel.startMusicStructureAnalysis()
            }
            .disabled(!viewModel.canAnalyzeMusicStructure)
            .help("Analyze the current audio locally and create musical section regions. Edited structure is protected.")
            .accessibilityLabel("Analyze Music Structure")

            Button("Cancel Music Structure Analysis") {
                viewModel.cancelMusicStructureAnalysis()
            }
            .disabled(!viewModel.isAnalyzingStructure)
            .help("Stop music structure analysis and keep the current regions.")
            .accessibilityLabel("Cancel Music Structure Analysis")

            Button("Apply Structure Rhythm to Beat Grid") {
                viewModel.applyDetectedStructureRhythm()
            }
            .disabled(!viewModel.canApplyStructureRhythm)
            .help("Apply the saved analysis BPM and first downbeat. Conflicting grid settings require confirmation; Undo is available.")
            .accessibilityLabel("Apply Structure Rhythm to Beat Grid")

            Button("Refine Structure Boundaries to Beats") {
                viewModel.refineMusicStructureBoundaries()
            }
            .disabled(!viewModel.canRefineMusicStructureBoundaries)
            .help("Align automatic section boundaries to nearby beats, preserving manual sections and the original analysis. Undo is available.")
            .accessibilityLabel("Refine Structure Boundaries to Beats")

            Button("Import Music Structure...") {
                Task { await viewModel.chooseAndImportMusicStructure() }
            }
            .disabled(!viewModel.canImportMusicStructure)
            .help("Import a result.json for the current audio as editable regions. Existing edited structure is protected.")
            .accessibilityLabel("Import Music Structure")

            Divider()

            Text("Recently Opened")

            if recentProjectsStore.entries.isEmpty {
                Text("No Recent Projects")
            } else {
                ForEach(recentProjectsStore.entries) { entry in
                    Button(entry.displayName) {
                        Task {
                            await viewModel.openRecentProject(entry)
                        }
                    }
                }

                Button("Clear Recent Projects") {
                    recentProjectsStore.clear()
                }
            }

            Divider()

            Button("Save Project") {
                Task {
                    await viewModel.saveProject()
                }
            }
            .keyboardShortcut("s", modifiers: [.command])

            Button("Save Project As...") {
                Task {
                    await viewModel.saveProjectAs()
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Divider()

            Button("Export Notation as MusicXML...") {
                Task {
                    await viewModel.exportNotationAsMusicXML()
                }
            }
            .disabled(!viewModel.canExportNotation)
        }
    }

    private var editCommands: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                viewModel.undoLastEdit()
            }
            .keyboardShortcut("z", modifiers: [.command])
            .disabled(!viewModel.canUndo)

            Button("Redo") {
                viewModel.redoLastEdit()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!viewModel.canRedo)
        }
    }

    private var windowCommands: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Show Notation Window") {
                openWindow(id: AppWindowID.notation)
            }
            .disabled(!viewModel.canShowNotationWindow)

            Button("Video Window") {
                viewModel.toggleVideoWindow()
            }
            .disabled(!viewModel.canToggleVideoWindow)
        }
    }

    private var toolsCommands: some Commands {
        CommandMenu("Tools") {
            Button("Tuner") {
                openWindow(id: "tuner")
            }
        }
    }

    private var helpCommands: some Commands {
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") {
                openWindow(id: "hotkeys-help")
            }
            .keyboardShortcut("/", modifiers: [.command])
        }
    }
}
