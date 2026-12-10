# JammLab Agent Guide

## Project Overview

JammLab is a native macOS SwiftUI app for musicians who practice and analyze local audio/video media. It imports local MP3/WAV audio files and MP4/MOV/M4V video files, plays audio through the app engine, draws a DAW-like peakform timeline, estimates BPM/key locally, supports loop practice, beat-grid alignment, markers, regions, metronome click, pitch shift, speed control, sidecar video following, and project persistence.

The project is an offline-first MVP. Keep the app local-only: no server, no paid APIs, no external audio downloads, and no YouTube integration at this stage.

## Architecture

- `ContentView` renders the main workspace and forwards user actions to `AudioPlayerViewModel`.
- `AudioPlayerViewModel` owns app state, import/open/save flows, playback state, notes, regions, loop range, beat grid settings, timeline navigation, and async task coordination.
- `Services/` contains replaceable boundaries: media import, video audio extraction, approximate analysis, playback, sidecar video following, peakform generation/cache, project documents, recent projects, beat-grid click.
- `Models/` contains stable domain data and pure helpers. Prefer putting reusable time/range logic here.
- `Views/` contains SwiftUI components. Timeline views render state and emit callbacks; they must not mutate project state directly.

## Important Rules

- Do not add network-backed features in the current MVP.
- Keep the offline/local processing approach intact.
- Video import is audio-first: extract the video audio into temporary app media cache while the project is unsaved, persist saved-project video audio into the project-local `media/` directory, use that audio in the existing playback/waveform/stem pipeline, and keep the sidecar `AVPlayer` muted as a follower rather than a sound source.
- Stem separation must not depend on user-installed `pipx`, Python, `audio-separator`, Demucs, `ffmpeg`, `onnxruntime`, `torch`, or `numpy`. Runtime separation goes through bundled `JammLabSeparatorHelper`, which must include the Python runtime, ffmpeg provider, and prefilled model cache for configured separator models.
- Regions are not a separate storage system. A Region is a `TimecodedNote` with `kind == .region`.
- Persist Region as `time + duration`. Do not persist Region `end`; use `regionEndTime` as a computed value.
- Temporary loop range is separate from saved Regions. Editing a temporary loop must not mutate a saved Region. Editing a saved Region must not silently move the temporary loop unless the user explicitly activates that Region as loop.
- Waveform, tempo track, region track, notes, loop markers, beat grid, and playhead must share one visible time range. Use `TimelineViewport` for `time <-> pixel`, zoom, pan, bounds, and intersections.
- The Notation track and Notation window must share score generation, harmony editing actions, selection, and the `AudioPlayerViewModel` playback clock. The window may lay out the full score in multiple systems, but it must not create a second notation storage model or a second playback source of truth.
- Future Notation features must export through the shared Notation export mechanism so MusicXML and later formats stay in sync with the app's Notation model.
- Heavy audio work must not run on the main thread. Analysis and peakform generation should stay async/background.
- Do not use system macOS alert/beep sounds for the metronome. Use the app's metronome sound abstraction.
- Keep hotkeys centralized in `AppHotkey`; Help > Keyboard Shortcuts is generated from it.

## Git Workflow

- `main` is the pre-release/release baseline. Do not change tracked files directly on `main`.
- Any task that creates, edits, renames, or deletes repository files must start from a dedicated task branch and go back to `main` through a GitHub Pull Request/MR.
- Keep one logical task per branch. Do not mix unrelated fixes, refactors, UI changes, or release work in the same branch.
- Read-only analysis, discussion, review, and planning tasks do not require a branch.
- If work is already happening on a suitable non-`main` branch for the same logical task, continue there instead of creating another branch.
- Final reports for file-changing tasks should include the current branch, changed files, verification performed, and a proposed English Conventional Commit message.
- Leave changes in the work tree. Only the user adds files to the Git index and creates commits. Do not perform git add, git commit, or equivalent actions through other tools or request permission for them. You can suggest the commit text in the final report.

## Changelog

- Update `CHANGELOG.md` for user-facing features, bug fixes, behavior changes, persistence/project-format changes, release/packaging changes, and notable UX changes.
- Add changelog entries under `## Unreleased` unless explicitly preparing a tagged release section.
- Keep entries concise and user-facing, matching the existing flat bullet style.
- Changelog updates may be a separate commit, but must stay in the same logical task branch.
- Internal-only refactors, tests, and agent/documentation-only changes do not need changelog entries unless they affect app users or release notes.

## Branch naming

Use descriptive kebab-case branch names:
- `feature/<area>-<task>` for new functionality.
- `fix/<area>-<bug>` for bug fixes.
- `ui/<component>-<change>` for visual changes, layout, controls, and colors.
- `refactor/<area>-<goal>` for structural changes without behavior changes.
- `spike/<area>-<question>` for research branches and experiments.
- `chore/<system>-<task>` for CI, dependencies, and project settings.
- `docs/<topic>` for documentation, `AGENT.md`, `README`, and instructions.
- `hotfix/` for urgent fixes on top of release or `main`.
Do not use vague names such as `ai-work`, `codex-fix`, `changes`, `update`, or `test`.

## Coding Guidelines

- Keep SwiftUI views declarative. Move business rules into ViewModels, Services, or pure Models.
- Prefer small pure helpers for time math, clamping, decoding normalization, and timeline coordinate conversion.
- Put new domain models in `Models/`, app services in `Services/`, app state coordinators in `ViewModels/`, and UI components in `Views/`.
- Put shared visual values in `DesignSystem/AppTheme.swift`. New colors, spacing, radii, font choices, icon sizes, and timeline dimensions should use tokens instead of hardcoded literals.
- When adding a design element with a color, explicitly decide whether the color belongs in Theme Colors settings. If it does, define the default hex and settings group. If it stays local/constant, briefly document why it should not be user-configurable.
- Put reusable UI in `Views/Components/`. Prefer `AppPanel`, `AppSectionTitle`, `AppControlButton`, `JammValueSlider`, and `NoteRowView` before adding local view helpers.
- New interactive controls, including buttons, toggles, sliders, number fields, pickers, and draggable timeline controls, must include a native `.help` tooltip and appropriate accessibility label/value. Reuse `ControlHelpText` for shared copy whenever a matching tooltip exists.
- App value sliders should use the shared `JammValueSlider` path and explicitly provide a `defaultValue`. Do not add direct SwiftUI `Slider` controls for app settings unless a task explicitly needs native macOS slider behavior.
- If a developer asks for an Ableton-style value slider, DAW-style value slider, drag value slider, or compact filled value slider, use the reusable `JammValueSlider` component instead of creating a new custom control from scratch.
- Every `JammValueSlider` instance must explicitly define `defaultValue`, `minValue`, `maxValue`, `step`, `precision`, and `accessibilityLabel`. Set `sensitivity`, `fillColor`, or `displayFormatter` explicitly when the standard drag feel, palette fill, or numeric display is not appropriate.
- If a developer asks for a numeric control, Ableton-style number field, drag-adjustable number field, or DAW-style numeric field, use the reusable `AbletonNumberField` component instead of creating a new custom control from scratch.
- `AbletonNumberField` is a compact macOS numeric control that selects on click without showing an insertion caret, supports drag-up/down adjustment, replacement keyboard entry, Enter commit, Escape rollback, focus-loss commit, and double-click reset to default.
- Every `AbletonNumberField` instance must explicitly define `defaultValue`, `minValue`, `maxValue`, `step`, `precision`, and `accessibilityLabel`. Set `sensitivity` explicitly when the standard drag feel is not appropriate.
- If `defaultValue`, `minValue`, or `maxValue` are not specified for a new numeric field, first look for existing constraints in the relevant model or ViewModel. If they are not present, ask the user/developer instead of inventing values silently.
- Example: `AbletonNumberField(value: $tempo, minValue: 40, maxValue: 240, defaultValue: AppDefaults.defaultTempoBPM, step: 1, sensitivity: 0.25, precision: 0, accessibilityLabel: "Tempo")`.
- Keep `ContentView` as a thin shell. Main workspace panel composition belongs in `Views/MainWorkspacePanels.swift`; feature-specific reusable controls belong in `Views/Components/`.
- Before changing UI, identify the owning component: `TopToolbarView` for global toolbar, `WaveformTimelineView` for timeline/stem lanes and no-file import prompt, `InspectorSidebarView` for notes/markers/regions, and `TransportBarView`/`TransportControlsView` for playback controls.
- Do not mix visual refactors with playback/audio architecture changes. Styling-only work should not change `AudioPlayerViewModel` public API without a clear reason.
- Avoid new hardcoded `Color(...)`, `.padding(16)`, `cornerRadius: 8`, fixed timeline heights, or repeated font definitions in views. If a value is part of the app style, add a semantic token first.
- Do not make broad visual redesigns in one pass. Prefer structural container cleanup, reusable components, and token extraction before changing the overall look.
- Use async/await for file/audio work. Cancel stale tasks when importing or opening a different project.
- Errors shown to users should be actionable and should not leave partially updated state.
- Avoid duplicate sources of truth. Do not store computed musical positions if absolute audio time can be converted through beat-grid settings.
- Prefer conservative refactors. Do not rewrite the audio engine, renderer, or UI unless the requested task needs it.

## Timeline Rules

- Timeline navigation is based on `TimelineViewport(duration:visibleRange:)`.
- All timeline layers must use the same visible range for rendering and interaction.
- Zoom changes visible duration; horizontal scroll pans visible range. Neither should change absolute note, region, loop, or playback times.
- Convert time to pixel with `TimelineViewport.xPosition(for:width:)`.
- Convert pixel to time with `TimelineViewport.time(forX:width:)`.
- Clip overlays through `TimelineViewport.intersection(start:end:)`.
- Future snapping, zoom-to-selection, follow-playhead, and minimap work should build on the same viewport model.
- Standalone notation views should project from the same measure/harmony model as the timeline Notation track. Window layout can use multiple systems, but row-local hit testing must resolve back to absolute audio time before mutating harmony symbols.

## Audio Rules

- Playback uses `MultiTrackAudioPlayer`, a unified `AVAudioEngine` path for original audio, stems, pitch/rate, and click.
- Keep `AudioPlaybackControlling` as the ViewModel-facing playback boundary; avoid adding direct `AVAudioEngine` calls to UI or ViewModel code.
- Playback clock in `AudioPlayerViewModel` is the source for UI time. Click scheduling belongs inside the playback engine, not in UI refresh loops.
- Peakform generation is handled by `CachedPeakformProvider`. It decodes audio once, downmixes to mono, creates multi-resolution min/max/rms levels for `samplesPerPeak` values `[128, 256, 512, 1024, 2048, 4096]`, and caches one v2 `.peakform` binary file under `Application Support/JammLab/PeakformCache` for unsaved projects and legacy fallback. Saved projects should persist project-specific peakforms through `ProjectArtifactStore` in the project-local `peaks/` directory.
- Corrupted, old, or incompatible peakform cache files should be ignored and regenerated. Do not add audio-side legacy `.peakform` cache lookup next to the source audio file.
- Saved-project artifacts live next to the `.jammlab` file: `stems/` for separated stem WAV files and `metadata.json`, `peaks/` for peakform binaries, and `media/` for extracted video audio. Default Save As should select/create the project folder and open sandbox security-scoped access on that folder. `StemModels` remains a shared backend dependency cache in Application Support, not a project artifact.
- `JammLabStemHelper` is the Swift job watcher for `StemJobs`, heartbeat, cancellation, and cache normalization. Do not move that IPC flow into Python unless explicitly requested.
- `JammLabSeparatorHelper` is the bundled PyInstaller one-dir Python backend. Build it with `scripts/build_separator_helper.sh`; the script prefetches separator models into the bundled cache, and Xcode only copies the already-built artifact into `Contents/Resources/JammLabSeparatorHelper`.
- Keep stem job directories versioned through `StemJobFiles.helperVersion` when changing helper protocol or backend visibility, so stale helper processes cannot process new jobs.

## Persistence

- Project files are JSON `.jammlab` documents.
- Audio access uses security-scoped bookmarks.
- Recent projects are stored in user defaults and capped to 10 entries.
- Project load must normalize/clamp duration-dependent state: beat grid, loop range, notes, regions, playback rate, pitch shift, and tempo.

## Documentation lookup

When working with Swift, SwiftUI, AppKit, AVFoundation, AVAudioEngine, CoreAudio, macOS sandboxing, GitHub Actions, or packaging, use Context7 to check current documentation before proposing or implementing changes.

Prefer Context7 documentation lookup for:
- Swift language APIs
- SwiftUI macOS components
- AppKit interoperability
- AVFoundation and AVAudioEngine
- macOS sandboxing and entitlements
- GitHub Actions and release packaging

When documentation is relevant, mention briefly which API or library was checked.

## Test review workflow

For implementation tasks that create, modify, rename, or delete source files, test files, project files, or behavior-affecting configuration:

1. After the implementation is complete and before the final report, spawn the `test_reviewer` subagent.
2. The `test_reviewer` subagent must be read-only and must not edit files.
3. Ask `test_reviewer` to review:
   - missing tests;
   - weak or misleading tests;
   - likely regressions not covered by tests;
   - flaky or timing-sensitive tests;
   - async/concurrency test risks;
   - whether existing tests need updates.
4. Wait for the review result.
5. Address valid test reviewer findings before the final report when the fix is in scope.
6. If a reviewer finding is rejected or deferred, explain why briefly in the final report.

Use `test_reviewer` especially for changes involving:
- Swift model or business logic;
- SwiftUI state behavior;
- AVAudioEngine, AVFoundation, CoreAudio, playback, timing, waveform rendering, BPM/key detection, or metronome logic;
- MusicXML, notation, harmony, markers, regions, beats, measures, or time-signature logic;
- persistence, project loading/saving, import/export, or migrations;
- bug fixes;
- refactoring that could change behavior.

Do not spawn `test_reviewer` for pure analysis-only tasks, DISCUSS mode, documentation-only edits, comment-only edits, or formatting-only changes unless tests are explicitly part of the request.

The main agent owns the final decision.
The main agent must not silently ignore `test_reviewer` findings.

## Maintainability review workflow

For implementation tasks that create, modify, rename, or delete source files, project files, or behavior-affecting configuration:

1. After the implementation is complete and before the final report, spawn the `maintainability_reviewer` subagent.
2. The `maintainability_reviewer` subagent must be read-only and must not edit files.
3. Ask `maintainability_reviewer` to review:
   - maintainability risks;
   - avoidable complexity;
   - duplicated logic;
   - unclear ownership boundaries;
   - unnecessary coupling;
   - premature or weak abstractions;
   - oversized functions, types, SwiftUI views, services, or managers;
   - duplicated or inconsistent state;
   - whether a smaller refactor should be done before finalizing.
4. Wait for the review result.
5. Address valid maintainability reviewer findings before the final report when the fix is in scope.
6. If a reviewer finding is rejected or deferred, explain why briefly in the final report.

Use `maintainability_reviewer` especially for changes involving:
- SwiftUI views or custom controls;
- state management;
- timeline, waveform, markers, regions, notation, harmony, or MusicXML logic;
- AVAudioEngine, AVFoundation, CoreAudio, playback, timing, BPM/key detection, or metronome logic;
- persistence, project loading/saving, import/export, or migrations;
- refactoring tasks;
- new services, managers, protocols, models, or shared utilities;
- changes that touch several files or architectural boundaries.

Do not spawn `maintainability_reviewer` for pure analysis-only tasks, DISCUSS mode, documentation-only edits, comment-only edits, formatting-only changes, or trivial one-line fixes unless maintainability/refactoring review is explicitly requested.

The main agent owns the final decision.
The main agent must not silently ignore `maintainability_reviewer` findings.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
