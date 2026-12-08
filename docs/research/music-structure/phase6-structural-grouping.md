# Phase 6 — Automatic structural grouping

## Implemented scope

Fresh **File > Analyze Music Structure** runs automatically compute A/B/C groups
before publishing sections. The inspector displays a read-only group letter beside
the existing region title. No additional track, command, inference provider or
editable title prefix is introduced. Existing title editing, region appearance,
selection and looping continue to use the same region identities.

This is a deterministic similarity baseline, not a validated musical-repeat
classifier. Functional labels are never inputs to grouping. A singleton also gets
a letter; a repeated letter means the algorithm grouped those sections. A′/A″,
automatic structural variants and manual group editing are not implemented.

## Architecture and decisions

- Reuse the Phase 1 inference module, NumPy dependency and bundled worker. Every
  fresh app analysis requests embeddings. `music_structure.grouping` performs
  grouping independently of CLI, Swift and functional classification.
- The worker enriches only its new, private output directory, validates the final
  contract, then publishes the existing completion envelope. Grouping failure
  fails the whole job rather than silently returning an ungrouped success.
- Worker protocol/helper version and job directory are **2** (`StructureJobs/v2`).
  Rebuild the bundled helper; an old helper is incompatible. The Swift service
  requires embeddings and the grouping header. Semantic validation belongs to
  the importer. Cancellation, stale-result protection and process reaping reuse
  the existing worker lifecycle.
- The normalized result stays schema 1 with an explicitly optional, independently
  versioned `structural_grouping` extension. Existing Phase 1 CLI analysis behavior
  remains unchanged; legacy files without the extension remain importable.
- The importer maps source-section indices into newly generated section/group
  UUIDs. Groups are assigned to `automaticStructure`, and algorithm parameters are
  preserved separately in `analysisMetadata.grouping`. Project format stays 16.
- Grouping and section import share one Undo transaction, including the existing
  rhythm decision. Grouping itself never changes BPM, Beat Grid or coordinates.
- There is no enrichment of old saved artifact bundles: each fresh analysis already
  has a new automatic structure ID and immutable artifact directory. Old projects
  do not gain groups merely by opening them. Existing edited structures retain
  the previous protection against automatic replacement.

## Algorithm v1

Input: validated floating-point embeddings `(4, T, 24)`, stem order bass/drums/
other/vocals, 100 Hz, frame origin zero, and chronologically valid section intervals.
The representation is contextual across stems; these are not four independent
instrument encodings.

For each section of at least 2 seconds, split its original-time interval into four
equal temporal bins. Select frame centers in each half-open interval using ceil
indices; aggregate means in float64, flatten stem/bin/feature dimensions, and L2
normalize. Compare normalized vectors by cosine similarity. Complete-link merging
requires every cross-pair to have similarity >= 0.90 and duration ratio <= 2.
The strongest pair merges first, with stable index-order ties. Complete-link avoids
transitive A~B~C joining when A and C do not meet the threshold. Work is bounded to
512 sections before constructing the pairwise matrix.

Groups receive A...Z, AA... labels in order of first occurrence. Short sections
and degenerate vectors (norm <= 1e-8) remain unassigned with explicit reasons.
Degenerate is not a claim that audio is silent: the algorithm does not inspect
waveform energy. Similarity scores are not confidence probabilities. Section
confidence and functional labels remain unchanged.

The threshold, duration ratio and pooling are heuristic choices, not calibrated
on independent annotations. Temporal pooling can miss repetitions with different
lengths, arrangements or alignment; high acoustic similarity can also create false
matches. Conservative under-grouping is visible in the measured examples below.

## Contract and persistence

`structural_grouping` requires:

- `schema_version: 1`, algorithm `temporal-cosine-complete-link-v1`;
- threshold 0.90, temporal_bins 4, minimum_section_seconds 2,
  maximum_duration_ratio 2;
- `assignments`: one nonnegative group index or null per source section;
- `unassigned_reasons`: one null, `short_section`, or `degenerate_embedding` per
  source section, consistent with assignment presence.

Indexes must be contiguous by first occurrence. Excluded zero-duration endpoint
sentinels cannot receive groups. Unknown versions/parameters, missing entries,
invalid types and malformed numbering fail import without partially changing the
project. UUIDs remain stable through save/load and Undo/Redo; new imports generate
new identities. Original `raw_result.json` is unchanged. Existing project-local
artifact persistence copies the embeddings; normal project decode never loads
arrays. Missing optional arrays do not prevent displaying persisted groups.

Changing a section's range clears its group and variant, because similarity was
computed for the previous range. Rename, color and no-op range changes retain the
membership. Deletion and range changes prune groups with no remaining members;
surviving groups keep their original UUID and letter (no renumbering). This rule
also applies to manually supplied group memberships when their material changes.
Boundary refinement clears memberships only for moved sections; the original
automatic structure remains available. Refinement may therefore remove many
visible group letters until a future regrouping workflow exists.

Display uses existing typography and secondary text theme colors. No new color
or theme-setting category is needed.

## Observed experiments — 2026-12-04

Apple M5 Pro; Python 3.12.13, MLX 0.32.4; unchanged pinned All-In-One MLX model.
Saved Phase 1 embeddings were processed without another inference run:

| Local sample/mode | Duration | Grouping including array load | Assignments (zero-based) |
|---|---:|---:|---|
| 000, native | 183.847 s | 0.0048 s | 0,1,2,3,4,5,6,7,7,8,null |
| 000, existing stems | 183.847 s | 0.0033 s | 0,1,2,3,4,5,6,7,7,8,null |
| 001, native | 242.370 s | 0.0037 s | 0,1,2,3,4,5,6,7,8,8,9,10,11,12,13,null |

A rebuilt frozen worker analyzed the real 183.847-second sample under a network
prohibition. End-to-end process time was **34.81 s**; pipeline including grouping
was **32.64 s**, RTF **0.178**. Grouping enrichment took **0.0108 s**. Model
initialization was 23.32 s and separation 5.93 s; model download time was zero.
Its assignments matched the saved-embedding run. Reported RSS was 5,187,043,328
bytes, measured through artifact export before grouping; MLX peak 4,442,475,516
bytes covers initialization/inference, not NumPy grouping or the entire app.

These are execution/compatibility observations, not quality scores. No independent
structural-group annotations were available. Functional labels are not treated as
ground truth, and the synthetic tests do not establish musical accuracy. The
sanitized `phase6-grouped-result-v1.json` fixture preserves actual Phase 1 section
layout plus actual computed assignments; no audio/arrays/weights are committed.

Local reports: `build/music-structure/phase6-smoke/` and
`build/music-structure/phase6-grouping-diagnostics.json` (not committed).

## Setup and verification

Use the existing pinned environment and helper build:

```sh
bash scripts/build_structure_helper.sh
python3 -m unittest discover -s JammLabStructureHelper -p 'test_*.py'
uv run --project research/music_structure --extra inference pytest research/music_structure/tests -m 'not inference'
python3 scripts/smoke_structure_helper.py \
  build/JammLabStructureHelper/dist/JammLabStructureHelper/JammLabStructureHelper \
  --report-dir build/music-structure/phase6-smoke --input /path/to/local-audio.wav
```

Swift tests use the repository's existing xcodebuild command with
`-only-testing:JammLabTests/StructureGroupingTests` and the existing MusicStructure,
StructureAnalysisWorker, StructureRhythm, project persistence and Beat Grid suites.
Regular unit tests may set `SKIP_BUNDLED_SEPARATOR_HELPER=1` and
`SKIP_BUNDLED_STRUCTURE_HELPER=1`; the packaged inference smoke remains opt-in.

Manual check:

1. Open a track in a fresh project and choose File > Analyze Music Structure.
2. In Inspector > Regions, inspect letters separately from Verse/Chorus names.
   Compare equal-letter sections by listening; differing letters are not proof
   that sections are musically unrelated.
3. Rename a region: its letter should stay. Change its bounds: its letter should
   disappear. Undo restores the previous membership and bounds.
4. Save, reopen and Save As: group identities, names and coordinates must survive.
5. Undo the analysis: both imported regions and grouping disappear together; Redo
   restores the same identities. Confirm rhythm behavior remains as in Phase 5.1.

## Automated verification results

- Swift regression: 112 executed, 111 passed, 1 opt-in inference test skipped,
  zero failures. Includes structure importer/domain/persistence/regions/refinement,
  grouping, worker, rhythm, project artifact/save-close and Beat Grid suites.
- Python research suite: 48 passed, 1 inference test deselected.
- Worker stdlib suite: 7 passed.
- Frozen real-audio worker smoke: passed with network denied.
- Complete app build with both bundled helpers: succeeded.
- Separate signed-app sandbox inference test: 1 passed (5.04 s), explicitly
  verifying imported grouping provenance, nonempty groups and exported embeddings.
- Required test, maintainability and Swift/UI reviews completed; reported gaps
  were fixed and regressions rerun. Missing embeddings now produce the structured
  incompatible-completion error instead of leaking an unrelated filesystem error.
- `git diff --check` passed; graphify AST graph updated.

Example focused Swift command:

```sh
SKIP_BUNDLED_SEPARATOR_HELPER=1 SKIP_BUNDLED_STRUCTURE_HELPER=1 \
xcodebuild test -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/music-structure-phase4 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/StructureGroupingTests
```

## Changed files

- `JammLab/Models/MusicStructure.swift`: grouping provenance, label lookup/formatting,
  unused-group pruning.
- `JammLab/Models/MusicStructureRegions.swift` and
  `MusicStructureBoundaryRefinement.swift`: range-dependent invalidation.
- `JammLab/Services/StructureAnalysisResultImporter.swift`: grouping DTO validation
  and domain mapping; `StructureAnalysisService.swift`: worker-v2 contract.
- `JammLab/Views/Components/InspectorSidebarView.swift`, `NoteRowView.swift`,
  `JammLab/Views/MainWorkspacePanels.swift`: separate derived inspector labels.
- `JammLabStructureHelper/runner.py`, `scripts/prepare_structure_bundle.py`,
  `scripts/smoke_structure_helper.py`: grouped worker pipeline, protocol and smoke.
- `research/music_structure/src/music_structure/grouping.py`, `contracts.py`,
  `schemas/result.json`: reusable grouping and validated optional contract.
- `JammLabTests/StructureGroupingTests.swift`, `StructureAnalysisWorkerTests.swift`,
  `MusicStructureBoundaryRefinementTests.swift`,
  `Fixtures/MusicStructure/phase6-grouped-result-v1.json`,
  `JammLabStructureHelper/test_runner.py`,
  `research/music_structure/tests/test_grouping.py`: deterministic and real-contract tests.
- `JammLab.xcodeproj/project.pbxproj`: new test source registration.
- `CHANGELOG.md` and this report: behavior and research documentation.

## Next step

Collect independently reviewed repeated-material relationships across several
styles, measure false joins and missed repeats, then tune or replace the grouping
representation. Do not equate successful execution with verified musical quality.
Regrouping edited/refined sections and A-prime variants need separate requirements.
