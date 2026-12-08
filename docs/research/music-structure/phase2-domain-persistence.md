# Music Structure — Phase 2: domain and persistence

## Outcome and scope

Phase 2 adds a provider-independent Swift domain, a pure importer for Phase 1 normalized result schema 1, and optional structure persistence in existing `.jammlab` documents. It supplies callable application integration without a UI action or Python execution. Automatic and edited structures remain separate; effective structure is computed. No Phase 1 inference code changed. No Phase 3 work is included.

Branch: `structure_analysis`. Phase 1 baseline: `75fd890`. No commits were created by this task.

## Architecture discovery and decisions

- `AudioPlayerViewModel` owns current project state. `ProjectDocumentSnapshot` and `ProjectPersistenceCoordinator.makeProject` build `JammLabProject`; `ProjectDocumentService` uses Foundation JSON encoding and atomic file writes. These paths now carry an optional `musicStructureState`.
- Existing project format is 16. Optional additive fields are the established compatibility mechanism. The project format remains 16; structure state has its own `schemaVersion = 1`. External result schema, structure schema, project version, model version and pipeline version remain separate.
- Existing timeline and analysis coordinates are `TimeInterval` seconds. Structure uses original audio seconds, independent of playback rate, pitch, viewport and Beat Grid. No beat/bar coordinates are persisted.
- `ImportedAudioFile.url` identifies decoded audio used for playback/analysis, while `sourceMediaURL` can identify an original video. Structure byte identity uses the former.
- `StemSourceFingerprint` uses path, size and modification time; it cannot be compared to Phase 1 SHA-256 file content fingerprints. `StructureAudioIdentity` streams a SHA-256 on a utility task, reusing the existing digest formatting helper. It is scoped to structure, not a new global invalidation framework.
- `ProjectArtifactStore` already owns the project directory and stems/peaks/media conventions. It now resolves optional structure bundle references without another cache, array decoder or binary dependency.
- Swift Foundation Codable behavior was checked through Context7: optional missing fields, custom validation and ISO-8601 timestamp parsing with/without fractional seconds. Tests use the existing XCTest app host and mocks.

## Domain

`Models/MusicStructure.swift` defines:

| Type | Responsibility |
| --- | --- |
| `MusicSection` | UUID identity, half-open `[startTime, endTime)` interval, function, optional group/variant/name/confidence, origin |
| `SectionFunction` | Open string vocabulary, with known presentation classification; future raw values survive save/load |
| `SectionOrigin` | Automatic, manual, imported, or preserved future value with safe unknown classification |
| `StructuralGroup` | UUID independent of its display label and section IDs |
| `MusicStructure` | UUID, ordered sections and groups; empty/partial structures valid |
| `StructureAnalysisMetadata` | Optional provider/version/commit/model/pipeline/date/source fingerprint/result schema/processing time and original per-section labels |
| `StructureAudioReference` | Attached audio duration and optional byte identity; distinct from source analysis provenance |
| `StructureArtifactReferences` | Bundle-relative file names plus optional project-relative bundle directory |
| `MusicStructureState` | Schema version, audio association, automatic and optional edited structure, provenance and artifact references |

`effectiveStructure = editedStructure ?? automaticStructure`. An explicitly empty edited structure overrides automatic data. It is not replaced with nil or merged. IDs are random UUIDs on each import; repeated import is a fresh automatic result. Once attached, IDs and group membership persist unchanged. Automatic results transported through JSON retain `.automatic` origin; `.imported` is for externally/human-authored material. Groups are never inferred from functional labels.

## Invariants and compatibility

`MusicStructureValidation` throws structured errors containing a code, location and actionable reason. It checks finite positive audio duration; `0 <= start < end <= duration`; chronological ordering; no overlap; unique section and group IDs; resolving group references; nonnegative variants with a group; optional finite calibrated confidence in `[0,1]`; valid optional SHA-256 strings; and safe relative artifact paths. Gaps, adjacent sections and empty collections are valid.

Persisted musical intervals are strict: no sorting, dropping, truncation, snapping or normalization of authoritative edits. State/audio durations may differ by at most 10 ms for decoder precision, but every persisted section must still fit the actual duration. Unknown future function/origin strings are retained and present as unknown. Unknown structure schema versions, malformed data or invalid structure fail the entire project load/save with an error; they are not silently removed. The previous open project remains in place on a failed open.

Old project documents without the new field decode to nil. No migration or manual rewrite is required. Absent fields remain absent when saving a project without structure. Older JammLab releases may ignore this additive field and discard it on save; use this version or newer when editing projects containing structure.

## Phase 1 importer contract

`StructureAnalysisResultImporter.importResult(_:audioDuration:audioFingerprint:)` performs no I/O, subprocess calls or inference. It preflights `schema_version`, decodes private DTOs, maps sections, preserves provenance and validates the domain. Unsupported versions and malformed JSON have separate errors.

The reader is intentionally tolerant of missing optional provenance/artifact fields and unknown labels, even though the Phase 1 producer's JSON Schema requires more fields. It consumes `audio.duration/fingerprint`, `analysis` provenance, `sections`, and artifact names. It does not import `rhythm`, sample-rate/channel/frame descriptors or producer correction records into the domain; the original normalized/raw result remains the diagnostic source for those fields.

Mapping is centralized in `function(for:)`:

- `intro`, `verse`, `chorus`, `bridge`, `solo`, `instrumental`, `interlude`, `breakdown`, `break`, `outro`, `unknown` map directly.
- `preChorus`, `pre-chorus`, `pre_chorus` → `preChorus`; corresponding post-chorus spellings → `postChorus`.
- Any other external classification → unknown, preserving both `label` and `raw_label` in provenance.
- `break` remains distinct from `breakdown`.
- Positive-duration unknown spans with raw `start` or `end` are retained. Only zero-duration raw `start` at 0 and raw `end` at source duration are excluded, with warnings. Zero-duration sections elsewhere fail.

Source intervals must first fit declared source duration. Source/target duration difference beyond 10 ms fails. Only an otherwise valid source endpoint exceeding a slightly shorter target is clamped, with an explicit warning. Ordering and overlaps are never repaired. Schema 1 confidence must be null/missing: logits are not interpreted as confidence. Import result warnings and verification status are returned to the caller; they are not additional authoritative musical data.

Example from an internal Swift caller:

```swift
let result = try StructureAnalysisResultImporter().importResult(
    jsonData,
    audioDuration: decodedDuration,
    audioFingerprint: knownSHA256 // nil explicitly means identity cannot be verified
)
try MusicStructureValidation.validate(result.state, duration: decodedDuration)
```

The application boundary is `await viewModel.importMusicStructure(from: jsonData)`. It computes the target file hash, rejects incompatible results and existing edited structure, updates structure/dirty state, and leaves BPM/Beat Grid unchanged. There is deliberately no import menu or CLI added to the macOS app in this phase.

## Audio identity and async lifecycle

- Comparable analyzer/target SHA-256 values must match; duration equality is never identity proof.
- Missing analyzer fingerprints remain missing in provenance. A separately computed attachment hash does not turn an unverified analysis into verified provenance.
- At project open and save, actual decoded duration and available content fingerprints are checked. Automatic structure without an analyzer fingerprint remains unverified after reopening even if its attachment hash matches. The transient verification verdict is recalculated, not persisted.
- Successful new-source installation or new project clears structure. Failed source/project opening preserves the current state.
- Audio lifecycle tokens invalidate in-flight imports even for same-file reopening. A per-import token ensures the latest request wins if two hashes finish in reverse order. Edited state is checked again after awaiting hashing. Hash cancellation propagates to its detached worker.
- There is no filesystem watcher. External changes are detected on import/open/save, not continuously during playback. Byte hashing intentionally rejects differently encoded/tagged copies even if the musical signal is equivalent. Video re-extraction may also differ in bytes; no perceptual or decoded-PCM identity framework was added.

## Artifact ownership and Save As

Musical state in the project document is authoritative. Raw/normalized results are reproducible analysis evidence. Embeddings/activations and metadata/metrics files are optional derived evidence; none is opened while decoding a project.

Imported names are retained relative to their source bundle, with `projectRelativeDirectory = nil`: they are explicitly unresolved, not developer-specific absolute paths. A future artifact attachment action may place the bundle under e.g. `analysis/structure/<id>/` inside the existing project root and set that directory. Phase 2 does not copy research output, garbage-collect it or invoke model/cache management.

`ProjectArtifactStore.structureArtifactURL` returns a URL only for a safe, existing regular file within the project root, including after symlink resolution. Missing/unresolved files return nil and never prevent displaying/loading saved sections. Save As retains references but does not copy optional research bundles: they may become unavailable in the destination. This is tested and does not affect authoritative structure.

## Fixtures and tests

`JammLabTests/Fixtures/MusicStructure/phase1-result-v1.json` is derived from the real native inference result at `build/music-structure/benchmark-isolated/000-native/cold/result.json`, produced by the Phase 1 pinned MLX commit `8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368`. Only the display filename was sanitized. Its 183.8470068027211-second duration, 11-section layout, labels, fingerprint, metadata and rhythm arrays remain actual model output. It contains no audio, weights or numerical ML artifacts.

`legacy-project-v16.json` is a minimal pre-Phase-2 document shape (no structure field), using an empty bookmark for serialization-only testing. Actual bookmark/open behavior uses temporary audio and existing test helpers.

Tests cover domain error cases, unknown persisted values, groups, effective empty overrides, actual schema compatibility, optional fields, source/target duration bounds, sentinel treatment, identity mismatch, fresh import IDs, actual-result import/save/load, legacy projects, optional artifact availability/Save As, ViewModel save/reopen, dirty state, unchanged rhythm, source replacement, and controlled asynchronous races.

Run from repository root:

```bash
SKIP_BUNDLED_SEPARATOR_HELPER=1 xcodebuild test \
  -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/music-structure-phase2 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/MusicStructureDomainTests \
  -only-testing:JammLabTests/StructureAnalysisImporterTests \
  -only-testing:JammLabTests/MusicStructurePersistenceTests \
  -only-testing:JammLabTests/ViewModelMusicStructureTests \
  -only-testing:JammLabTests/TimelineProjectLogicTests \
  -only-testing:JammLabTests/ProjectStateNormalizerTests \
  -only-testing:JammLabTests/ViewModelProjectRestoreTests \
  -only-testing:JammLabTests/ProjectPersistenceCoordinatorArtifactTests \
  -only-testing:JammLabTests/ProjectArtifactStoreTests \
  -only-testing:JammLabTests/ProjectPersistenceCoordinatorMediaTests \
  -only-testing:JammLabTests/ViewModelProjectSaveCloseTests \
  -only-testing:JammLabTests/BeatGridAndTempoMapTests \
  -only-testing:JammLabTests/ViewModelVideoProjectPersistenceTests

research/music_structure/.venv/bin/pytest research/music_structure/tests -m 'not inference' -q
```

No ML runtime or model downloads are required for Swift tests. The Python command uses the Phase 1 isolated environment; setup remains documented in its README. Initial validation passed 49 Swift tests before final reviewer additions. Phase 1 lightweight suite passed 36 tests, with one inference test deselected. Final post-review run: **74 Swift tests passed, 0 failures** (25 new structure tests plus 49 existing regression tests). Evidence: `build/music-structure-phase2/final-tests.log` and its `.xcresult` under `build/music-structure-phase2/Logs/Test/`. The earlier open-test failure came from testing a plain temporary URL as security-scoped; the test now uses the existing `isSandboxed: { false }` injection. No production security rule was weakened.

## Review and readiness

Plan, test, maintainability and Swift reviews were read-only. Addressed findings: attachment identity must not upgrade missing analyzer provenance; source-duration validity must precede target normalization; per-import ordering guards; isolated duplicate-ID assertions; and testing the full ViewModel save path.

The domain/persistence foundation is ready for Phase 3; final regression checks passed. Phase 3 should consume `effectiveStructure`, derive visual positions through `TimelineViewport`, and expose unknown/unverified provenance and optional-artifact availability appropriately. It should not change persisted seconds or infer groups from functions. UI import controls, rendering, editing/undo, inference orchestration, artifact attachment/copy lifecycle, boundary refinement and clustering remain future work. Formal independent quality evaluation and production memory optimization remain Phase 1 follow-ups; no performance or quality claims were remeasured here.


## File inventory

Created:

- `JammLab/Models/MusicStructure.swift`
- `JammLab/Models/MusicStructureValidation.swift`
- `JammLab/Services/StructureAnalysisResultImporter.swift`
- `JammLab/Services/StructureAudioIdentity.swift`
- `JammLab/ViewModels/AudioPlayerViewModel+MusicStructure.swift`
- `JammLabTests/MusicStructureDomainTests.swift`
- `JammLabTests/StructureAnalysisImporterTests.swift`
- `JammLabTests/MusicStructurePersistenceTests.swift`
- `JammLabTests/ViewModelMusicStructureTests.swift`
- `JammLabTests/Fixtures/MusicStructure/phase1-result-v1.json`
- `JammLabTests/Fixtures/MusicStructure/legacy-project-v16.json`
- `docs/research/music-structure/phase2-domain-persistence.md`

Modified:

- `JammLab/Models/JammLabProject.swift` — optional structure encoding/decoding and strict validation.
- `JammLab/Models/ProjectEditableState.swift` — persisted dirty-state comparison; undo model unchanged.
- `JammLab/Services/ProjectPersistenceCoordinator.swift` — snapshot-to-document propagation.
- `JammLab/Services/ProjectArtifactStore.swift` — safe optional bundle resolution.
- `JammLab/ViewModels/AudioPlayerViewModel.swift` — structure state and operation tokens.
- `JammLab/ViewModels/AudioPlayerViewModel+Project.swift` — lifecycle reset, transactional restore, identity checks, save snapshot.
- `JammLab/ViewModels/AudioPlayerViewModel+UndoDirty.swift` — structure included in persisted dirty state.
- `JammLab.xcodeproj/project.pbxproj` — explicit sources/test fixture resource membership.
- `CHANGELOG.md` — additive persistence capability.

`git diff --check` passes. `graphify update .` refreshes the ignored local graph; its parser reports partial extraction for several existing Swift/C files, not compiler failures. No Phase 1 source, production analysis pipeline, Beat Grid, playback engine or UI files changed.
