# Phase 5 — conservative boundary alignment

## Behavior

File > Refine Structure Boundaries to Beats applies one undoable operation to
existing structure-linked regions. It does not rerun inference or add a track.
This is conservative alignment to the project's Beat Grid, not evidence that
musical segmentation quality has improved. Correct the grid before invoking it.

The initial policy is explicit invocation and nearest-beat alignment. No implicit
refinement occurs after analysis, BPM changes, grid alignment or loading.
The maximum movement is min(250 milliseconds, one quarter of the original
boundary's local beat duration). There is no new numeric setting or theme token.

- Use the existing TempoMap and BeatGridCalculator, including tempo and time
  signature changes. Only actual beat markers are candidates; audio endpoints
  are not fabricated candidates by clamping. Exact ties choose the earlier beat.
- Protect 0/audio duration and every endpoint belonging to a non-automatic
  section (manual, imported or unknown origin). Existing rename/range editing
  marks the section manual, so both of its boundaries are protected.
- Exact shared endpoints are one boundary and move atomically. Distinct
  endpoints remain distinct: never close gaps, collapse sections, reorder,
  overlap, merge or delete sections. Crossing an original neighboring boundary
  is forbidden; conflicting simultaneous moves are rejected together.
- No tempo, no eligible changes or explicitly empty edited structure is a no-op.
- Preserve section/group IDs, labels, custom names, origin, metadata and original
  automaticStructure. Clear confidence only on adjusted sections. Store the
  resulting structure in the existing editedStructure field.
- Reproject through existing regions, preserving note IDs and colors. BPM/grid,
  playback rate, pitch, selected region and the temporary loop range are unchanged.
  If the active loop's region moves, detach its link while retaining loop playback.
- Undo/Redo restores the complete existing editable state. No-op creates neither
  an edited copy nor an undo action.
- Disable invocation while importing audio/results or running structure analysis.

## Architecture and compatibility

Pure algorithm: JammLab/Models/MusicStructureBoundaryRefinement.swift.
The ViewModel command is in AudioPlayerViewModel+MusicStructure.swift; JammLabApp
owns the menu action, with tooltip/accessibility label. Existing domain validation,
region projection, Undo and project serialization are reused. Schema/project
versions remain unchanged; no worker, Python, packaging or artifact changes.

A refined structure uses the existing edited-state protection against replacement
by another analysis. Original automatic analysis and raw result remain available.
No processed/automatic third persisted copy or provenance timestamp is invented.

The conservative collision policy can leave boundaries off-grid intentionally.
This phase does not use activations, audio onsets, downbeat detection or clustering;
alignment to bars and automatic refinement are not implemented. Accuracy depends
on the existing grid. Formal quality comparison is still pending.

## Verification and manual use

1. Open a project with analyzed structure; align its Beat Grid.
2. Run File > Refine Structure Boundaries to Beats.
3. Nearby automatic boundaries move; manual sections stay fixed. A distant
   boundary or a pair that would collapse stays in place.
4. Undo/Redo; confirm region colors/selection and temporary loop range survive.
5. Save/reopen; confirm refined regions remain. Changing BPM alone does not move them.

Lightweight tests (no models required):

```sh
SKIP_BUNDLED_SEPARATOR_HELPER=1 SKIP_BUNDLED_STRUCTURE_HELPER=1 \
xcodebuild test -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/music-structure-phase4 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/MusicStructureBoundaryRefinementTests
```

Verification: 74 tests passed in the structure/domain/importer/persistence/regions/
BeatGridAndTempoMap regression run. Test review then requested a populated edited
structure/provenance fixture; the final 13-test refinement suite passed. These
runs cover 75 distinct tests, with no failures. The dense tempo-reset fixture
checks 300 boundary pairs for valid intervals and idempotence. Evidence:
`build/structure-phase5-regression.log` and `build/structure-phase5-review-tests.log`.
Full application build with both bundled helpers succeeded; evidence:
`build/structure-phase5-app-build.log`. ML inference was not rerun because the
inference pipeline is unchanged. No claim of independent musical-quality
improvement is made. Local graphify AST update and `git diff --check` passed.

Plan review, test review, maintainability review and Swift/macOS review completed.
The configured plan reviewer was unavailable; the existing read-only fallback
reviewer performed that review. Its conflict/loop/confidence recommendations
were implemented. Test review's additional preservation fixture was added;
maintainability and Swift reviews found no remaining issues. SwiftUI command
menu, disabled state, help and accessibility APIs were checked through Context7.

Changed files:
- `JammLab/Models/MusicStructureBoundaryRefinement.swift` — pure refinement.
- `JammLab/ViewModels/AudioPlayerViewModel+MusicStructure.swift` — guarded command,
  region projection and Undo transaction.
- `JammLab/JammLabApp.swift` — File menu command.
- `JammLabTests/MusicStructureBoundaryRefinementTests.swift` — 13 tests.
- `JammLab.xcodeproj/project.pbxproj` — source/test registration.
- `CHANGELOG.md` and this report.

Branch: `feature/music-structure-boundary-refinement`. No commits created.
Future structural grouping remains separate Phase 6 work; no A/B/C assignment,
embeddings processing or new inference algorithm was introduced here.
