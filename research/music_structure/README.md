# Music Structure Analysis — Phase 1 worker

Standalone, local Apple Silicon research pipeline. No Swift/UI/production pipeline
changes. See the [research report](../../docs/research/music-structure/report.md)
for measured results, limitations and the conditional recommendation.

## Setup

From the repository root, with `uv` installed:

```sh
uv sync --project research/music_structure --locked --extra inference --extra prepare
research/music_structure/.venv/bin/music-structure prepare --cache-dir build/music-structure/cache
```

Python is pinned to native arm64 CPython 3.12.13. `uv.lock` pins the full dependency
resolution, including upstream git commit. The virtual environment lives only in
`research/music_structure/.venv`. Model preparation needs network access and Metal;
it downloads verified structure weights and converts official htdemucs weights.
`prepare` records download/conversion-or-cache-check timings and SHA-256 hashes in
`cache/preparation.json`. Downloads are never included in analysis timings.

Caches and generated outputs belong in ignored `build/music-structure/`.
The cache contains `structure/`, `demucs/`, `torch/` (conversion input), and optional
Numba/Matplotlib caches. No audio, weights or generated arrays belong in Git.
Do not change the production separator environment to run this experiment.

After preparation, inference uses explicit local model paths and disabled automatic
conversion. It works with networking denied. Conversion extras may be removed with
`uv sync --project research/music_structure --locked --extra inference` after setup.
The model is `harmonix-fold0`, not the upstream eight-fold ensemble.

## Analysis

```sh
research/music_structure/.venv/bin/music-structure analyze \
  --input /path/to/song.wav --output-dir build/music-structure/song \
  --cache-dir build/music-structure/cache --embeddings --activations

research/music_structure/.venv/bin/music-structure analyze \
  --input /path/to/song.wav --stems-dir /path/to/saved-project/stems \
  --output-dir build/music-structure/song-reused \
  --cache-dir build/music-structure/cache --embeddings --activations
```

Input: mono/stereo WAV, FLAC, MP3, M4A, AAC or OGG, subject to installed decoder
support. WAV/M4A/MP3 were exercised; other formats remain unverified. Corrupt,
empty, multichannel and non-finite audio fail explicitly. Timestamps are seconds
on the decoded original timeline; there is no cropping, snapping or beat-grid edit.

`--stems-dir` requires canonical `bass.wav`, `drums.wav`, `other.wav`, `vocals.wav`
and JammLab `metadata.json` declaring `htdemucs.yaml`. It validates source size,
44.1 kHz stereo, identical stem frames, duration within one original sample,
and finite samples. It records file hashes and legacy provenance. Size/duration
checks cannot prove sample alignment or source identity; review provenance before
using a moved/copied cache. Two- and six-stem caches are explicitly rejected.
The adapter applies no amplitude normalization or trimming.

Outputs:

- `result.json`: normalized version 1 contract, with null confidence and optional paths.
- `raw_result.json`: unmodified model fields/labels, including beat positions.
- `embeddings.npy`, `activations.npz`: only when requested; missing requested data fails.
- `artifacts.json`: shapes, dtypes, axes, 100 Hz frame mapping, labels, interpretation, provenance.
- `metrics.json`: stage timings, RTF, process RSS and MLX memory scopes.

The schemas are in `src/music_structure/schemas/`; runtime validators additionally
check finite times, sorted non-overlapping sections and in-range rhythm events.
The final section can be shortened by at most one 100 Hz frame to correct upstream
frame rounding; every correction is recorded and the raw endpoint is preserved.
Unknown model labels map to `unknown`, with their original text retained.

Output publication uses a temporary sibling directory. A failed run preserves a
prior successful result. Existing output requires `--force`; replacement refuses
foreign files/subdirectories/symlinks and validates the previous contract. Use one
writer per destination. Do not run concurrent analyses on a shared backend instance.

Exit codes: `0` success, `2` input/contract error, `3` runtime/dependency failure,
`4` benchmark with failed runs. `--verbose` prints tracebacks. Keyboard interruption
uses Python's normal interruption exit behavior.

## Benchmark and mode comparison

Copy `examples/dataset.example.json` to an ignored local location and replace the
placeholder audio paths. Relative paths resolve against the manifest directory.
The 12 slots cover six genre groups; they are a collection plan, not bundled songs.
`annotation` and `features` are inventory fields; the benchmark does not score them.
Each track runs native mode and, when specified, existing-stem mode. Each mode uses
a fresh process for its cold/warm pair. Warm retains models, not results or stems.

```sh
research/music_structure/.venv/bin/music-structure benchmark \
  --dataset /path/to/local-dataset.json --output-dir build/music-structure/benchmark \
  --cache-dir build/music-structure/cache --artifacts

research/music_structure/.venv/bin/music-structure compare \
  --native-dir build/music-structure/song --reused-dir build/music-structure/song-reused \
  --output build/music-structure/comparison.json
```

`benchmark.json`, `summary.txt`, per-pair environment metadata and worker logs
preserve successes and failures. Cold means a fresh Python worker with prefetched
weights, not cold OS disk/Metal/compiler caches. Total analysis timing includes
validation, imports within the backend, model initialization, inference and large
artifact export; it ends before small result/metrics JSON publication. CLI startup
and process spawning are outside that timer. Warm still repeats decode/separation.
RSS is the process lifetime high-water mark (bytes on macOS), so warm RSS is not a
per-track peak. MLX peak resets per run and covers only its allocator. Do not sum
the two memory figures. No result cache is implemented.

A mode comparison reports agreement, never quality against ground truth.

Offline verification on a host supporting `sandbox-exec`:

```sh
sandbox-exec -p '(version 1)(allow default)(deny network*)' \
  research/music_structure/.venv/bin/music-structure analyze \
  --input /path/to/song.wav --output-dir build/music-structure/offline \
  --cache-dir build/music-structure/cache --embeddings --activations
```

## Manual quality evaluation

Create independent annotations using `examples/annotation.example.json` and the
annotation schema. Measure against the original audio, not a cropped copy. Prefer
adding `fingerprint: "sha256:..."` from the audio file's SHA-256; otherwise identity
is checked only by filename and duration (10 ms tolerance). Do not generate
annotations from predictions and claim them as independent ground truth.

```sh
research/music_structure/.venv/bin/music-structure evaluate \
  --prediction build/music-structure/song/result.json \
  --reference /path/to/manual-annotation.json \
  --output build/music-structure/quality.json
```

Boundary precision/recall/F1 use `mir_eval.util.match_events` maximum-cardinality
one-to-one matching at 0.5 and 3 seconds. Track start and each track's own end are
excluded. Empty event sets score zero, following mir_eval. Reference gaps and null
or unknown labels are excluded from functional accuracy; their explicit interval
edges still participate in boundary scoring. Unknown predictions and prediction
gaps are errors on labeled reference time. Labels are lowercased/trimmed; `inst`
maps to `instrumental`, `start`/`end`/unrecognized names map to `unknown`. No fuzzy
synonym guessing is performed. Per-label precision/recall use duration, with null
for a zero denominator. Optional `group` is ignored in Phase 1.

## Tests

Lightweight setup and deterministic tests require neither MLX nor weights:

```sh
uv sync --project research/music_structure --locked
research/music_structure/.venv/bin/pytest research/music_structure/tests -m 'not inference'
research/music_structure/.venv/bin/pytest research/music_structure/tests -m integration
```

Restore inference extras before running expensive smoke tests:

```sh
uv sync --project research/music_structure --locked --extra inference
MUSIC_STRUCTURE_AUDIO=/path/to/song.wav MUSIC_STRUCTURE_CACHE=build/music-structure/cache \
  research/music_structure/.venv/bin/pytest research/music_structure/tests -m inference
```

Unit tests cover contracts, labels, invalid audio, artifacts, atomic replacement,
stems, evaluation, benchmark serialization and retained-model semantics. Integration
covers CLI behavior. Inference tests are explicitly marked and skipped without the
environment variables. No changes were made to normal Xcode test selection.

For a reproducible arithmetic-only evaluation without audio or model weights:

```sh
research/music_structure/.venv/bin/music-structure evaluate \
  --prediction research/music_structure/examples/synthetic-prediction.json \
  --reference research/music_structure/examples/synthetic-reference.json \
  --output build/music-structure/synthetic-quality.json
```

These hand-authored toy intervals have one boundary shifted by 0.2 seconds:
expected F1 is 1.0 at both tolerances and duration-weighted label accuracy is 0.9.
The zero fingerprint is a placeholder, and artifact paths are illustrative;
this is not a real inference result or musical-quality evidence.

Existing application regressions used during this phase (repository root):

```sh
python3 -m unittest JammLabSeparatorHelper/test_runner.py
SKIP_BUNDLED_SEPARATOR_HELPER=1 xcodebuild test \
  -project JammLab.xcodeproj -scheme JammLab -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/music-structure/app-tests \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/BeatGridAndTempoMapTests \
  -only-testing:JammLabTests/StemWorkflowLogicTests \
  -only-testing:JammLabTests/ProjectArtifactStoreTests
```
