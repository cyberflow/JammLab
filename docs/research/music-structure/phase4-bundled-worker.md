# Phase 4 — bundled local structure analysis

## Scope and architecture

The user selected a self-contained bundled worker. Phase 3 regions remain the UI
and editing model; no Structure Track or second domain model is introduced.
Swift owns process lifecycle, staging, cancellation, validation, project state
and Undo. Python is a one-job adapter around the unchanged Phase 1 reusable
pipeline. Existing StemJobs/JammLabStemHelper and separator runtime are unchanged.

The separate runtime is necessary: the pinned MLX stack uses Python 3.12.13,
whereas the existing separator uses Python 3.14.5. It is built with uv 0.11.2 and
PyInstaller 6.22.3 from research/music_structure/uv.lock, on Apple Silicon.
Provider commit 8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368, harmonix-fold0 and htdemucs
remain the Phase 1 selections. No production code calls a developer Python or uv.

## User workflow

1. Open local audio or a project.
2. File > Analyze Music Structure. Inspector shows indeterminate stage progress.
3. Sections appear as existing regions. Existing region editing/looping/Undo works.
4. File > Cancel Music Structure Analysis cancels preparation/inference/import.
5. Save or Save As persists sections and optional analysis files.
6. A structure with manual edits is never replaced or merged automatically.

Source replacement, project opening, new project and Undo invalidate pending
analysis. A late result cannot apply to another audio asset. The SHA256 importer
checks actual source bytes and original audio duration before committing one
undoable edit. Rhythm output does not modify BPM or Beat Grid.

## Protocol and process lifetime

StructureAnalysisService implements StructureAnalyzing, isolated from the UI.
One run at a time per service. Jobs live in Application Support/JammLab/
StructureJobs/v1/<UUID> (inside the app container when sandboxed). Audio and
eligible stems are copied in cancellable chunks, preserving source audio bytes.

request.json uses protocolVersion=1, jobID, audioRelativePath and optional
stemsRelativeDirectory. Paths are relative to the job. Worker writes atomic
status.json (phase/message) and, only after inference/export, result.json
completion envelope pointing to output/result.json. Swift requires normal exit 0,
matching protocol/job IDs, terminal completed status and all four standard
regular files. Python validates bundled model hashes before inference.

Process output goes to a file rather than a potentially blocked pipe.
A failed run reports bounded diagnostics. There is a 30-minute timeout.
Cancellation signals only the owned process, waits up to two seconds, escalates
to SIGKILL and reaps it off the main actor before removing staging. Normal app
quit waits for cancellation. Abrupt OS termination/crash recovery and cache
garbage collection are not implemented.

The process has a minimal environment, job-local HOME/TMPDIR and writable
Numba/matplotlib caches. Models remain immutable in the signed bundle.
MLX-audio-io RECORD, signature and ABI checks remain enabled. Build/embed scripts
refresh native RECORD hashes after relocation and final native signing, before
the app's outer signature is generated. No integrity-check bypass is used.

## Stems

Reuse requires htdemucs.yaml, exactly vocals/drums/bass/other, readable files and
matching original source path, size and modification time. Incompatible metadata
uses native source separation. Staged metadata retains original provenance.
Phase 1 adapter validates sample rate/layout/duration/finite samples and uses its
documented model ordering. A failure during reused-stem inference is reported;
it does not silently switch models. Relocated project metadata that cannot prove
compatibility falls back conservatively to native separation.

## Artifacts and persistence

Each successful output moves to immutable StructureResults/<job UUID> outside
the temporary job before import. Unaccepted output is removed; accepted bundles
remain available for Undo. Their source URL is transient undo state, not an
absolute persisted project path. On save, ProjectArtifactStore copies available
files to analysis/structure/<automatic structure UUID> beside the .jammlab
document. Save As copies the bundle to the new project. Copy precedes document
publication; save failure restores in-memory references. An abandoned copy may
remain harmlessly unreferenced. Conflicting immutable destinations fail explicitly.

result.json, raw_result.json, artifacts.json and metrics.json are exported.
Embeddings/activations are not requested by app analysis in this phase; existing
references are copied when available. Missing optional artifacts never prevent
display of persisted sections. No numerical arrays are loaded during decoding.
Project v16/domain schema1 remain unchanged; existing optional artifact directory
field is reused. No migration is required.

## Build and tests

Build-time installation/model acquisition can use network; runtime is offline:

```sh
scripts/build_structure_helper.sh
# Then build normally in Xcode (both bundled helpers must have been built).
```

Bundle: build/JammLabStructureHelper/dist/JammLabStructureHelper.
Source model cache defaults to build/music-structure/cache; override
STRUCTURE_MODEL_CACHE if needed. The build uses an isolated build/.../venv.
The application embeds runtime, native libraries, model manifest/weights and
collected ThirdPartyNotices. Build-only conversion dependencies are removed
before PyInstaller packaging.

```sh
python3 -m unittest discover -s JammLabStructureHelper -p 'test_*.py'
python3 -m unittest discover -s scripts -p 'test_separator_dependencies.py'
uv run --project research/music_structure --extra inference pytest research/music_structure/tests -m 'not inference'

# Offline standalone smoke (synthetic audio if --input is omitted)
python3 scripts/smoke_structure_helper.py \
  build/JammLabStructureHelper/dist/JammLabStructureHelper/JammLabStructureHelper \
  --input /path/to/local/song.wav --report-dir build/structure-smoke

# Full signed app-host sandbox smoke; no helper skip for structure.
TEST_RUNNER_MUSIC_STRUCTURE_BUNDLED_SMOKE=1 SKIP_BUNDLED_SEPARATOR_HELPER=1 \
xcodebuild test -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/music-structure-phase4 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/StructureAnalysisWorkerTests
```

Lightweight app tests set SKIP_BUNDLED_STRUCTURE_HELPER=1 and
SKIP_BUNDLED_SEPARATOR_HELPER=1; the ML smoke explicitly skips unless opted in.
Packaging CI builds both helpers; protocol tests are lightweight. GitHub Actions
environment precedence was checked through Context7 before adding CI settings.
Process sandbox inheritance and PyInstaller metadata collection/signing were
also checked during design.

## Observations and remaining limits

Apple M5 Pro: standalone packaged helper under network-denying sandbox analyzed
183.847 seconds of real audio into 11 sections in 27.555 seconds wall time
(includes frozen startup; RTF 0.150). This is not directly comparable to warm
Phase 1 timings. No new independent musical-quality claim is made.
Signed app-host sandbox inference of a synthetic 20-second WAV passed in
8.426 seconds, including model processing and Swift import. This verifies actual
Metal/audio decoder use after final signing, not just helper capabilities.

The final bundle is approximately 662 MiB including collected notices. Peak memory is not remeasured;
Phase 1's 5.58–7.22 GiB remains a planning estimate, not a packaged measurement.
Formal quality evaluation, sustained performance tuning, Developer ID/notarized
distribution testing, cache cleanup and crash recovery remain future work.
Collected notices include codec material; LGPL redistribution obligations and
model provenance require final release audit. The feature is ready for local
use and subsequent boundary-refinement work; no Phase 5 algorithm is implemented.


## Final verification — 2026-12-01

- 87 selected Swift tests passed, zero failures/skips. This includes domain,
  importer, persistence, regions, Save As, video project persistence and the
  opted-in bundled inference test. Final signed app-host ML smoke: 5.068 seconds
  for the synthetic 20-second fixture (warm filesystem/Metal caches possible).
- Phase 1 lightweight suite: 36 passed, one inference test deselected.
- Worker/protocol/post-signing RECORD tests: 6 passed.
- Existing dependency/CI-selection checks: 11 passed.
- Final bundled build/self-test passed; native decoder integrity, signature and
  ABI checks remain enabled. git diff --check passed.
- Local graphify AST update completed (9,315 nodes).
- GitHub-hosted CI, public Developer ID/notarized distribution and final codec
  license obligations are not claimed verified by these local tests.

Evidence is under build/structure-phase4-final-tests.log and its xcresult in
build/music-structure-phase4/Logs/Test, build/structure-helper-build.log, and
build/JammLabStructureHelper/reports/offline-real. Generated binaries, models,
audio and reports are ignored by Git.

Required test, maintainability and Swift/macOS reviews were performed. Findings
were addressed: cancellation retains ownership until cleanup; artifact rollback,
Undo/Redo and completion validation have regression tests; input generation
clears stale files; resolved artifact sources remain inside the project;
the saved clean snapshot is captured before async cleanup; close-save refuses
to discard a concurrently completed analysis; Save As retains balanced access
to the source folder and restores it on failure; Undo prefers the copied bundle
in the current project. Security-scoped user-selected folder behavior was
reviewed against Foundation documentation; the end-to-end Save As tests use
app-container fixtures rather than automating the macOS folder picker.

## Manual acceptance

1. Build both helpers and the app; open a WAV/MP3 or saved project.
2. Run File > Analyze Music Structure. Confirm status, then regions and unchanged
   BPM/Beat Grid. User Python/uv is not needed at runtime.
3. Start another analysis, cancel, then immediately try Analyze/Quit: cancellation
   remains busy until the process exits, without a stale result or busy error.
4. Save, reopen, Save As into a different folder, edit a region and Undo. Confirm
   sections survive and analysis/structure/<UUID> contains the copied JSON files.
5. For sandbox folder access, repeat step 4 with a reopened project outside the
   app container using the actual folder picker. A cancelled/failed Save As must
   leave the original project usable.
6. Existing edited structure must not be overwritten by a new analysis.

## Changed files

New reusable/runtime files:
- JammLab/Services/StructureAnalysisService.swift
- JammLab/ViewModels/AudioPlayerViewModel+StructureAnalysis.swift
- JammLabStructureHelper/{runner.py,JammLabStructureHelper.spec,Helper.entitlements,NOTICE.txt,README.md,test_runner.py}
- JammLabTests/StructureAnalysisWorkerTests.swift
- scripts/{build_structure_helper.sh,embed_structure_helper.sh,prepare_structure_bundle.py,finalize_structure_bundle.py,smoke_structure_helper.py}

Existing integration files:
- JammLab/ViewModels/AudioPlayerViewModel.swift and extensions MusicStructure,
  Project and UndoDirty
- JammLab/Models/ProjectEditableState.swift
- JammLab/Services/{ProjectArtifactStore,ProjectPersistenceCoordinator}.swift
- JammLab/Utilities/JammLabAppDelegate.swift
- JammLab/JammLabApp.swift, Views/MainWorkspacePanels.swift and
  Views/Components/InspectorSidebarView.swift
- JammLab.xcodeproj/project.pbxproj, .github/workflows/ci.yml,
  scripts/separator_ci_changes.py
- research/music_structure/{pyproject.toml,uv.lock} (build dependency group only)
- README.md, CHANGELOG.md and this report

Phase 1 inference implementation is unchanged. No commits or public releases
were created. Next feature phase is boundary refinement, requiring its own
requirements; this implementation does not snap, merge or cluster sections.
