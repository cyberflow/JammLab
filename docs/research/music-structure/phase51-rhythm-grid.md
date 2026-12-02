# Phase 5.1 — structure rhythm and Beat Grid

## Result and scope

Structure analysis/import now preserves its detected rhythm and can apply a
constant grid from its BPM and first downbeat. This supersedes the earlier
Phase 2–5 rule that importing structure never modifies the Beat Grid.
Sections remain at their original absolute times; only the separate Phase 5
refinement command moves eligible boundaries.

The user chose one BPM plus a first-downbeat anchor, confirmation for manual
conflicts, and replacement of the whole tempo map on acceptance. This is not a
variable-tempo grid, meter detector or independent quality improvement.

## Data boundary and persistence

StructureAnalysisResultImporter decodes a private RhythmDTO from schema-1
rhythm.bpm/beats/downbeats, then explicitly maps to optional StructureRhythm in
MusicStructureState.detectedRhythm. Provider events remain source audio seconds.
BPM must be finite/positive when available; event arrays must be finite, strictly
increasing, nonnegative and within the declared source duration. Optional/null
fields stay unavailable. Old results without rhythm still import.

Persisted validation permits the existing 10 ms source-versus-decoded duration
tolerance at the final audio boundary. Rhythm is authoritative provenance but
does not directly mutate playback. It is not stored as Python DTOs.

BeatGridSettings.rhythmSource is an optional open string vocabulary:
approximateAnalysis, structureAnalysis, manual; unknown future values survive
round-trip and receive conservative confirmation. Existing projects decode
without a migration/version bump. Missing source is unknown, except an empty
automatic tempo receiving the existing default fallback can be treated as
approximate. Fresh audio starts with approximate provenance.

## Application policy

- Require both a usable BPM and a first downbeat before audio end. A first beat
  alone is insufficient; no replacement anchor of zero is fabricated.
- Retain the base time signature. Detector BPM counts detected beats; the app
  stores quarter-note BPM. Convert using detectedBPM * 4 / beatUnit so the
  denominator-beat duration remains 60 / detectedBPM. Retain the original value
  separately and label both units in the inspector. Use existing 0.1-BPM
  normalization. Values outside 0.1...999.9 after conversion cannot be applied;
  provenance/sections still import.
- Replace a differing approximate automatic grid without prompting.
- A different manual, previous structure, legacy or unknown grid requires a
  decision. Any tempo/time-signature/beat-anchor marker requires confirmation.
- Keep Current Grid imports the structure and detected rhythm while retaining
  the active grid and markers. Apply Structure Rhythm changes BPM, firstBeatTime,
  automaticFirstBeatTime and source, and removes ALL tempo-map markers, including
  meter changes and beat resets. Ordinary notes/regions remain.
- The dialog names both sets of values, counts markers to remove, and explains
  meter preservation and Undo. Keep is the default.
- All sections/grid/marker changes publish in one existing Undo transaction.
  Grid application uses the existing playback/metronome/notation update boundary.
- Late approximate tempo cannot overwrite a completed rhythm decision. Direct
  manual BPM/offset/meter edits and adding/editing/moving/deleting tempo-map
  markers disable pending automatic tempo acceptance.
- Modal confirmation rechecks lifecycle, structure, current settings and markers.
  A stale decision fails without partially importing/applying the result.
- File > Apply Structure Rhythm to Beat Grid can apply saved rhythm later,
  including when musical sections have manual edits. It uses the same conflict
  policy, never replaces those sections, and repeated application is a no-op.

The inspector displays detected beat rate/downbeat and the current base grid,
source and match/difference status. Presence of tempo-map markers reports a
difference even if the base BPM matches. No new theme colors or numeric controls.

## Implementation and review

Changed integration areas: MusicStructure/BeatGridSettings/validation models;
pure result importer; injected NSAlert confirmation in the existing structure
document service; new AudioPlayerViewModel+StructureRhythm extension; structure
import publication; approximate-analysis priority; manual timeline/marker actions;
project initialization; inspector/workspace/menu wiring; Xcode registration,
CHANGELOG and README. StructureRhythmTests.swift contains focused tests.

Plan review used the existing read-only fallback after the configured model was
unavailable. Required test, maintainability and Swift/macOS reviews completed.
Findings were addressed: marker-deletion late-analysis coverage, later Apply
success/Undo/no-op coverage, and a private external rhythm DTO rather than direct
decoding into the persisted domain type. NSAlert modal response/default-button
behavior was checked through Context7 AppKit documentation.

## Verification

The expanded regression run executed 113 tests: 112 passed, one opt-in bundled
ML inference test skipped, zero failures. It covers rhythm, domain, importer,
persistence, project restoration/save, regions, refinement, tempo maps/grid and
worker lifecycle. Post-review importer/domain separation checks are recorded in
build/structure-phase51-post-review.log. No Python or ML pipeline was modified;
expensive inference/benchmarks were not rerun.

Evidence: build/structure-phase51-final-tests.log and its xcresult under
build/music-structure-phase4/Logs/Test.

    SKIP_BUNDLED_SEPARATOR_HELPER=1 SKIP_BUNDLED_STRUCTURE_HELPER=1 \
    xcodebuild test -project JammLab.xcodeproj -scheme JammLab \
      -destination 'platform=macOS,arch=arm64' -derivedDataPath build/music-structure-phase4 \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
      PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
      -only-testing:JammLabTests/StructureRhythmTests \
      -only-testing:JammLabTests/StructureAnalysisImporterTests \
      -only-testing:JammLabTests/MusicStructurePersistenceTests

## Manual checks and limitations

1. Open fresh audio and Analyze Music Structure. Compare detected and active
   values in Inspector; the first downbeat becomes beat 1, not necessarily zero.
2. Set a different BPM/beat-1 manually, then import/analyze another result for the
   same audio (without edited structure). Keep must preserve the grid while
   adding sections; Apply must use detected values.
3. Add a tempo/meter marker and use File > Apply Structure Rhythm to Beat Grid.
   Confirm that the warning mentions removal. Apply, Undo and Redo must restore
   the complete grid/markers without moving musical sections or the loop.
4. Save/reopen; inspect detected rhythm and source. Later Apply works even after
   renaming/editing a structure region.
5. A result without downbeats must leave the grid unchanged and report rhythm
   unavailable for application.

A constant grid may drift on live recordings or variable tempo. The preserved
base meter is user-selected, not inferred from downbeats. Old projects whose
structure was imported before this phase have no detectedRhythm until a result
is imported/analyzed again; raw artifacts are not parsed on normal project load.
No A/B/C grouping or Phase 6 work is included.

Branch: feature/structure-rhythm-grid. No commits created.

Final validation (2026-12-02): the post-review importer/persistence/rhythm subset
passed all 27 tests. Full application build with both bundled helpers succeeded
(build/structure-phase51-app-build.log). AST graph update completed with 9,404
nodes; git diff --check passed. The application was built for local manual
verification; the folder-picker/dialog workflow has not been driven by GUI automation.
