# JammLabStructureHelper

One-shot offline Apple Silicon worker for the existing music_structure package.
Build with scripts/build_structure_helper.sh; the Xcode embed phase copies/signs
it and refreshes native RECORD entries. No user Python is required.

Protocol, lifecycle, manual testing and known distribution limitations:
[Phase 4 report](../docs/research/music-structure/phase4-bundled-worker.md).

runner.py is deliberately not a watcher: Swift owns jobs, cancellation and
publication. --job accepts only app-owned staged directories. --self-test checks
models plus actual MLX and native audio loading; --capabilities is read-only.
