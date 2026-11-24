# Music Structure Analysis — Phase 1 research report

Evaluated 2026-11-24. Scope: standalone local research only. Recommendation:
**CONDITIONAL GO for further validation**, not production integration approval.

## 1. Executive summary

The pinned All-In-One MLX implementation successfully analyzed two real local
recordings on Apple Silicon, exported functional sections and rhythm, and produced
embeddings and activation arrays. Six native/reused-stem cold/warm analyses also
succeeded under an OS network-denial profile. The measured RTF was comfortably
below the research target of 0.5. One existing JammLab four-stem cache was usable
without changing production separation, with close agreement to native inference.

This establishes feasibility, not musical accuracy. No independently annotated
real-song dataset was available. Boundary F1 and functional-label quality targets
therefore remain unmeasured. Synthetic tests verify evaluation arithmetic only.
High memory use, upstream API instability, the single-fold model selection and
limited genre coverage require further research before a UI or shipping worker.

## 2. Existing JammLab architecture and reuse

Discovery used `AGENTS.md`, `AGENTS.local.md`, `CONTRIBUTING.md`, the existing
graphify graph and direct source inspection. Relevant boundaries:

| Area | Existing implementation and implication |
|---|---|
| App state/UI | `ContentView` forwards to `AudioPlayerViewModel`; production analysis stays untouched. |
| Approximate analysis | `Services/AudioAnalyzer.swift` reads at most 90 seconds, downmixes via `AudioSampleConverter`, estimates tempo from RMS autocorrelation and key with Goertzel/chroma profiles in detached work. It does not produce ML section boundaries or a detected beat/downbeat sequence. |
| Beat grid | `BeatGridCalculator`, `TempoGridCalculator`, `BeatGridSettings` project tempo/meter/offset onto the shared timeline. Future detected beats must remain separate evidence until explicitly adopted; no grid changes here. |
| Playback/timeline | `MultiTrackAudioPlayer` owns engine playback; `TimelineViewport` provides time/pixel mapping. Neither is an inference dependency. |
| Other ML | Native Basic Pitch/RTNeural stem transcription is separate from structure analysis; no existing MLX runtime was found. |
| Separation | Swift `JammLabStemHelper` watches versioned `StemJobs/v6` files, owns heartbeat/cancellation/status and invokes the bundled PyInstaller `JammLabSeparatorHelper`. JSON request/status/result and `cancel.request` are the existing future IPC pattern. |
| Python packaging | Production uses CPython 3.14.5, pinned pip requirements and a bundled runtime; this is incompatible with blindly sharing an experimental MLX dependency environment. Production runtime/build inputs remain unchanged. |
| Models | Helper manifest lists `htdemucs.yaml`, `htdemucs_6s.yaml`, `UVR-MDX-NET-Inst_HQ_5.onnx`; build script prefetches them. Runtime shared cache is Application Support `StemModels`. |
| Artifacts | `ProjectArtifactStore` writes saved project `stems/`, `peaks/`, `media/`; unsaved files use app caches. Peaks are custom multi-resolution min/max/RMS, not usable as ML spectral input. |
| Stems | `StemModels.swift` defines canonical names and `StemCacheMetadata`; saved four-stem WAVs plus metadata are directly reusable through validation. Swift `normalizeStems` renames/copies, rather than normalizing sample amplitude. |
| Testing | XCTest app tests, separate manual performance scheme, Python unittest helper tests and deterministic separator smoke fixtures. No committed representative music/structure annotation dataset was found. |

No general experimental-worker convention existed. Reusable implementation lives
in `research/music_structure/src/music_structure`, tests alongside it, and this
report under `docs/research/`. Generated data remains in ignored `build/`.
`uv` was available and is also used by the evaluated upstream project; a separate
`pyproject.toml`/`uv.lock` keeps experiment dependencies reproducible without
altering the production pip lock. No duplicate Swift IPC, domain model, storage,
playback or source-separation infrastructure was introduced. The PoC is a reusable
Python library, not a production worker protocol implementation.

## 3. Selected model and version

- Provider: `all-in-one-mlx` 1.0.14, commit
  `8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368`.
- Model: **harmonix-fold0**, one existing checkpoint. No new ensemble implemented.
  This differs from upstream's default `harmonix-all` eight-fold ensemble, so its
  published accuracy/performance must not be attributed to this experiment.
- Converted weight source revision: `da5f3474503fde41860b454a48bc9e7899cd5dfa`.
- Weight SHA-256: `2d04d162842b048c34d9476c061f2612e4b9cd339d264aa2fb6ec88c59fde1c0`.
- Config SHA-256: `669edb57eb2e1a527081b0e1c41455314a5a1b093f30b2407d9ba356e6f0a2d5`.
- Native separation: demucs-mlx 1.4.14, htdemucs checkpoint
  `955717e8-8726e21a.th`, converted to local safetensors plus validated config.

The package refuses a provider installation with a different git commit. Both
structure files are checked against their pinned hashes before inference. Demucs
uses its safe-cache loader with automatic conversion disabled. Converted file
hashes and preparation timings are recorded separately in `preparation.json`.

[MLX source](https://github.com/ssmall256/all-in-one-mlx/tree/8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368),
[original method](https://arxiv.org/abs/2307.16425).

## 4. Installation and runtime requirements

Upstream declares Python >=3.10 and Apple Silicon/macOS 14+. The tested environment
uses native CPython 3.12.13, MLX 0.32.4, natten-mlx 0.3.3, mlx-audio-io 1.3.24,
NumPy 2.5.5 and mir_eval 0.8.2. All resolved dependencies are pinned by `uv.lock`.
The actual machine and benchmark dependency inventory are recorded in `evidence.json`.
The environment manager was uv 0.11.2. Context7 documentation checks covered MLX
lazy evaluation/memory APIs, mir_eval event matching and uv exact/offline syncing.
This run does not establish compatibility with every macOS release from 14 onward.

Structure checkpoints download with upstream immutable URLs and SHA checks.
Demucs 1.4.14 needs `[convert]` extras, including PyTorch/Demucs, for first-time
conversion. After removing PyTorch and the preparation-only packages with
`uv sync --locked --extra inference --offline`, an additional network-denied native
inference smoke test passed (7.30 seconds for the pytest run). This verifies the
runtime-only path, rather than merely inferring it from imports.
Preparation is explicit and separate from timing. No global Python installation is
modified. Caches are supplied through `--cache-dir`, not the production app cache.

Metal was inaccessible inside the agent's default sandbox; inference succeeded
with host GPU access. A separate `sandbox-exec` profile denied networking while
allowing local/GPU operations. This demonstrates offline inference, not compatibility
with JammLab's final signed App Sandbox or packaged runtime.

## 5. Verified capabilities and required adaptations

| Capability | Finding |
|---|---|
| Sections/labels | Verified on two real tracks; normalized contract exported. |
| Beats/downbeats/BPM | Verified available, raw beat positions preserved. No beat-grid adoption. |
| Embeddings/activations | Verified from actual installed single-fold inference, not inferred from README alone. |
| External stems | Upstream has 4-stem and 6-to-4 paths. This PoC intentionally accepts only validated JammLab four-stem caches. |
| Formats | WAV fixtures plus real M4A and MP3 verified. FLAC/AAC/OGG exposed through installed decoders but not separately exercised. |
| Offline | Six complete benchmark runs succeeded with networking denied after preparation. |
| Confidence | No calibrated section confidence supplied; normalized confidence is always null. |
| Structural A/B/C | Not provided here; no clustering or structural-group metrics implemented. |

A verified upstream bug affects the single-model path: helpers pass
`return_embeddings`, while `AllInOneMLX.__call__` does not accept that keyword.
`SingleModelAdapter` consumes the flag and forwards the input unchanged; the model
already returns final hidden states. A deterministic regression test covers this.
No installed library files are patched. Compilation is disabled in this PoC.

Demucs's high-level constructor hardcodes its cache. The backend therefore calls
the same upstream decode/apply functions with an explicitly loaded local model,
seed 1234, one shift, overlap 0.25 and upstream batch size 2. The model loader can
return a one-member bag, so initialization evaluates its contained models. No
custom separation, boundary detector or labeling algorithm is implemented.

The reference `mlx` spectrogram path is selected for a stable explicit configuration;
upstream's optional guarded `mlx_fast` path is not evaluated here. Four stems are
mono-averaged in bass/drums/other/vocals order into log-filterbank spectra, with
44.1 kHz input, 2048-sample windows, 441-sample hop, 81 bins and 100 Hz frame rate.

## 6. Functional taxonomy and normalized contract

The installed model's ten raw labels, in head order, are:
`start`, `end`, `intro`, `outro`, `break`, `bridge`, `inst`, `solo`, `verse`, `chorus`.
`inst` becomes `instrumental`; start/end and unrecognized labels become `unknown`.
Original labels remain in `raw_label`. No guessed aliases or confidence values.

`schemas/result.json` defines version 1. Runtime validation supplements JSON Schema
with finiteness, chronology, no overlap and duration bounds. Rhythm arrays are
strictly increasing and in range; unavailable rhythm values are null. Optional
artifact paths are null when not requested. Requested unavailable artifacts cause
failure rather than a partial successful result. The original model result is
stored separately. All time units are seconds on the original decoded timeline.

Upstream duration is `ceil(duration*100)/100`. Only the final endpoint may be
shortened by up to 10 ms; that correction is recorded. No snapping, merging,
clustering or boundary refinement takes place.

## 7. Embeddings and activations

Observed single-fold embeddings are float32 `(4, T, 24)`: instrument, frame,
feature. For the 183.847-second track, `T=18385`. These are the final normalized
hidden states, after contextual processing including cross-instrument attention;
they are not independent stem descriptors. Frame `i` maps to `i/100` seconds,
with centered windows and zero-padded edges. A section can select frame centers
in `[start,end)` without inference reruns; no pooling/clustering is done here.

Activation NPZ heads: beat `(T,)`, downbeat `(T,)`, segment/boundary `(T,)`, label
`(10,T)`, all float32. The first three are sigmoid outputs and the last is softmax
across the raw label order above. They are not raw logits, and calibration has not
been established. In particular they are not section-level confidence scores.
`artifacts.json` records dtype, shape, axes, head interpretation, ordering,
temporal mapping, duration and stem provenance. NPY/NPZ use no pickle payloads.

## 8. Existing stems investigation

The evaluated saved cache declares `htdemucs.yaml`, settingsVersion 2 and legacy
backend identifier `JammLabSeparatorHelper/1`. Its exact historical Python
separator version is not recorded, so it must not be claimed to be the current
0.44.2 build. Four stereo 44.1 kHz files had identical frames and matched original
decoded duration. Legacy source size matched; per-file SHA-256 hashes were saved.
Absolute path/size/mtime metadata is not cryptographic proof of provenance or
sample alignment. The adapter reports this limitation instead of claiming proof.

Current production audio-separator uses mono-reference mean/std normalization
before Demucs and restores scale afterward; its output writer limits peaks at a
default 0.9 threshold. Native demucs-mlx's API path does not apply that same wrapper
normalization. Production helper filename normalization does not alter samples.
Different decoders, shifts, quantization and amplitude behavior can change model
inputs even when checkpoint names match. The adapter does not attempt to undo
unknown historical normalization.

On this one track, both modes produced 11 sections. All ten internal boundaries
matched at both 0.5 s and 3 s; time-weighted functional agreement was about 99.7%
on native-labeled regions. Embedding shapes matched but values differed. Detailed
activation/embedding differences and memory/timing comparisons are in
`evidence.json`. This is mode agreement, not a ground-truth quality result, and
cannot establish interchangeability across genres or separation models.

Two-stem vocal/instrumental output lacks required instruments. Upstream can sum
six-stem guitar/piano into other, but that changes the separation distribution and
may silently truncate mismatched lengths. This PoC rejects six-stem caches rather
than endorsing that untested conversion. Native inference remains available.

## 9. Benchmarks

See [evidence.json](evidence.json) for phase timings, memory, dependency inventory,
normalized outputs and all earlier observations. Final sequential run, with no
other agent-launched inference running concurrently:

| Track / mode | Execution | Duration (s) | Total (s) | RTF | Sections | RSS GiB | MLX GiB |
|---|---|---:|---:|---:|---:|---:|---:|
| local-soul-cover / native | cold | 183.847 | 6.983 | 0.0380 | 11 | 5.58 | 4.14 |
| local-soul-cover / native | warm | 183.847 | 5.643 | 0.0307 | 11 | 5.59 | 4.14 |
| local-soul-cover / existing_stems | cold | 183.847 | 2.338 | 0.0127 | 11 | 5.62 | 3.67 |
| local-soul-cover / existing_stems | warm | 183.847 | 1.286 | 0.0070 | 11 | 5.63 | 3.67 |
| local-rock / native | cold | 242.370 | 9.468 | 0.0391 | 16 | 6.83 | 5.40 |
| local-rock / native | warm | 242.370 | 9.778 | 0.0403 | 16 | 7.22 | 5.40 |

Host: Mac17,9, Apple M5 Pro, 48.0 GiB RAM, macOS 27.2.1.
Earlier repetitions ranged more widely, including a run overlapping the smoke
test; those are retained with scope labels rather than averaged into this table.

Cold means fresh process with prepared weights; OS/Metal/compiler caches are not
flushed. Warm means the same backend instance retains its structure/separation
models; decode, separation and inference repeat. No cached-result mode exists.
RTF is measured analysis time divided by decoded audio duration. Download and
conversion timing is separate. Artifact export is included; final small JSON
publication and CLI/process startup are outside the analysis timer.

Process RSS is a lifetime high-water mark through artifact export, not an isolated
per-track peak. Warm RSS includes the preceding cold run. MLX peak is reset per
analysis but covers only its allocator, not total process/system memory. The two
figures overlap and must not be added. First baseline inference was 13.679 s
(RTF 0.0744), reflecting additional compilation/cache warmup; it is retained as a
separate initial observation rather than hidden in a best-case claim.

## 10. Quality evaluation and dataset

**Real-world quality pending:** no independently annotated reference set was
provided or found in repository fixtures. No predictions were relabeled as ground
truth. The two local recordings cover a soul bass-cover recording and a rock
recording; they are not a representative 10–20 composition dataset. Progressive
rock, jazz, electronic, live/variable-tempo and non-standard structures remain
unevaluated. The 12-slot manifest template documents how to add them locally.

The reusable evaluator uses mir_eval maximum-cardinality matching for boundary
precision/recall/F1 at 0.5 and 3 seconds, excluding track endpoints. Functional
accuracy and per-label precision/recall are weighted by interval duration.
Unknown/null reference time is excluded; unknown predictions are errors on known
reference labels. Gaps and endpoint rounding behavior are explicitly tested.
Empty boundary sets score zero; zero functional denominators are null. Group
annotations are optional and ignored. Identity is checked by optional SHA-256,
otherwise filename plus duration, with the weaker check reported.

Synthetic fixture tests cover perfect agreement, shifted boundaries, duplicate
candidate boundaries, missing labels, gaps and partial duration overlap. These
validate implementation, not music quality. Research targets F1@0.5 >=0.70,
F1@3 >=0.85 and functional accuracy >=0.75 cannot yet be assessed. RTF <=0.5 was
met for the limited measured runs, not established as a hardware-wide guarantee.

## 11. Licensing and distribution considerations

Source license inspection: All-In-One original and MLX port are MIT; demucs-mlx,
natten-mlx, mlx-spectro and mlx-audio-io declare MIT. MLX and mir_eval also use MIT.
The original [All-In-One weight repository](https://huggingface.co/taejunkim/allinone)
declares MIT, but has an empty descriptive model card; retain provenance from the
original checkpoint through conversion rather than assuming source-code licensing
alone covers arbitrary weights. The MLX conversion source retains the upstream
MIT license. [Demucs](https://github.com/facebookresearch/demucs/blob/main/LICENSE)
has an MIT license; the exact official checkpoint identity is recorded.

Dependencies also include NumPy/SciPy/PyTorch BSD-style notices, soundfile and its
bundled libsndfile licensing, and mlx-audio-io codec notices. In particular its
installed package contains LAME LGPL material and minimp3/DLPack notices. MIT
metadata for a wrapper is not an exhaustive license for its binary contents.
Production distribution will need a wheel/binary/codec notice and obligation audit,
including converted weights. No new binaries or weights are distributed by this
PoC, and no claim of final packaging/notarization/legal clearance is made.

## 12. Known limitations

- Only one single-fold checkpoint, two real recordings and one legacy stem cache.
- No independent real-song quality scores or comparison against the original model.
- No verified parity across formats, decoders, precision, MLX versions or hardware.
- Several GB of peak memory; long-track scaling and low-memory machines untested.
- Backend depends on pinned upstream internal helper signatures; upgrades require
  adapter and artifact-contract regression tests.
- No cancellation/progress IPC, production sandbox packaging, concurrency support,
  result-cache reuse or app persistence integration in this phase.
- Legacy stem metadata cannot establish exact separator version or sample identity.
- Seeded separation is reproducible in configuration, not guaranteed bit-identical
  across GPU kernels or OS versions.

## 13. Integration risks and fallback

Keep inference out of the UI process. Future integration should reuse the existing
Swift job lifecycle/cancellation pattern, introduce a separately packaged worker
only after memory/offline packaging validation, and consume the normalized schema.
Do not reuse production's Python 3.14 runtime without a compatibility experiment.
Model outputs may include start/end/unknown spans and tempo/meter errors; quality
review must precede automatic musical navigation or grid adoption.

The original All-In-One implementation was inspected at commit
`18e78903c0365147a2c5d4e5e57ebf88cb7d800e`. It uses PyTorch, Demucs, NATTEN and
madmom-related preprocessing and downloads checkpoints from Hugging Face. It remains
a potential parity reference/fallback, but was not installed or benchmarked because
the MLX path ran successfully with narrow compatibility adaptations. No second
production provider was implemented. If annotated quality or memory tests fail,
run an isolated reference parity study before selecting a different backend.

## 14. Reusable components

- `backend.py`: pinned model preparation, checksums, model lifecycle, native inference.
- `audio.py`: validation and conservative saved-JammLab-stems adapter.
- `contracts.py`, `schemas/`: backend-independent normalized result and annotations.
- `pipeline.py`: orchestration, validation and transactional artifact publication.
- `artifacts.py`: array export and temporal/semantic metadata.
- `benchmark.py`, `evaluation.py`, `comparison.py`: repeatable measurement and scoring.
- `cli.py`: argument parsing only; library functions remain directly callable.
- `tests/`: deterministic backend fixtures plus separate integration/inference markers.

## 15. Validation and checkpoint record

1. Discovery: repository/upstream inspected; existing components and isolated location identified.
2. Baseline: real local M4A analyzed; raw model result and optional arrays exported.
3. Pipeline: reusable library, thin CLI, normalized/schema-validated output implemented.
4. Stems: real four-stem cache accepted; native/reused comparison executed; two/six rejected explicitly.
5. Evaluation: offline multi-file benchmark executed; synthetic evaluation infrastructure tested;
   independent real-world quality explicitly pending.
6. Final validation: deterministic tests, inference smoke, existing helper tests and focused
   Swift regressions; reviewer findings addressed. Final counts: 36 lightweight tests, 1 opt-in ML smoke, 11 existing Python helper
   tests and 27 focused Swift tests passed.

The first Swift regression attempt failed signing a stale performance-test bundle
in shared build output. A fresh isolated derived-data directory passed all 27
selected tests (beat-grid/tempo map, stem workflow logic, project artifact store).
No production source files were changed. The report, package, examples and tests
are internal research additions, so no user-facing changelog entry is needed.

## 16. Recommendation and next step

**CONDITIONAL GO**: local inference, required artifacts and conservative four-stem
reuse are demonstrated, and observed speed is promising. Conditions before moving
toward production are an independently annotated 10–20 track evaluation, broader
stem/decoder parity, long-track/low-memory tests and a distribution audit. First
add manual references to the local dataset and run the existing evaluator; do not
start Structure Track UI or production integration based only on mode agreement.

## File inventory and review notes

All additions are confined to these two new directories; no existing tracked
production files were modified.

- `research/music_structure/`: `.gitignore`, `.python-version`, `pyproject.toml`,
  `uv.lock`, `README.md`.
- `src/music_structure/` within that package: `__init__.py`, `__main__.py`,
  `audio.py`, `backend.py`, `contracts.py`, `artifacts.py`, `pipeline.py`,
  `benchmark.py`, `evaluation.py`, `comparison.py`, `cli.py`.
- `src/music_structure/schemas/`: `result.json`, `annotation.json`.
- `tests/`: `conftest.py`, `test_contracts.py`, `test_pipeline.py`,
  `test_evaluation.py`, `test_benchmark.py`, `test_comparison.py`, `test_inference.py`.
- `examples/`: `dataset.example.json`, `annotation.example.json`,
  `synthetic-prediction.json`, `synthetic-reference.json`.
- `docs/research/music-structure/`: `report.md`, `evidence.json`.

Plan, test and maintainability reviews were performed read-only. The configured
plan-review model was unavailable, so an available default reviewer performed
that review. All substantive findings were accepted: the single-model keyword
adapter, endpoint rounding policy, force-output ownership and alias checks,
evaluation endpoint handling, successful warm-run coverage, stem rejection cases,
semantic artifact compatibility and memory measurement through export. None were
deferred. There were no Swift changes requiring a Swift-specific code review.

`graphify update .` refreshed the ignored code graph. It reported partial parsing
of ten existing Swift/C files and refreshed community labels from hub names;
these pre-existing parser limitations do not affect Python tests or the app build.
