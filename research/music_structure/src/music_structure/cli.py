"""Thin command-line entry point. Exit 2=input/contract, 3=runtime, 4=benchmark failures."""
import argparse
import json
from pathlib import Path
import sys
import traceback

from .contracts import AnalysisError, read_json, write_json


def parser():
    root = argparse.ArgumentParser(description='Local music structure research worker (Phase 1; no app integration).')
    sub = root.add_subparsers(dest='command', required=True)
    prepare = sub.add_parser('prepare', help='Download/verify structure weights and convert native Demucs weights')
    prepare.add_argument('--cache-dir', type=Path, required=True)
    for command in ('analyze', '_benchmark-pair'):
        child = sub.add_parser(command, help='Analyze one local file' if command == 'analyze' else 'Internal benchmark worker')
        child.add_argument('--input', type=Path, required=True)
        child.add_argument('--output-dir', type=Path, required=True)
        child.add_argument('--cache-dir', type=Path, required=True, help='Prepared cache; inference never downloads')
        child.add_argument('--stems-dir', type=Path, help='Saved JammLab four-stem directory with metadata.json')
        if command == 'analyze':
            child.add_argument('--embeddings', action='store_true')
            child.add_argument('--activations', action='store_true')
            child.add_argument('--force', action='store_true', help='Replace only a prior complete analysis after successful inference')
        else:
            child.add_argument('--artifacts', action='store_true')
    bench = sub.add_parser('benchmark', help='Run fresh-process native/existing-stem cold/warm pairs')
    bench.add_argument('--dataset', type=Path, required=True)
    bench.add_argument('--output-dir', type=Path, required=True)
    bench.add_argument('--cache-dir', type=Path, required=True)
    bench.add_argument('--artifacts', action='store_true', help='Export embeddings/activations in each run')
    evaluation = sub.add_parser('evaluate', help='Compare result.json with independently annotated reference JSON')
    evaluation.add_argument('--prediction', type=Path, required=True)
    evaluation.add_argument('--reference', type=Path, required=True)
    evaluation.add_argument('--output', type=Path, required=True)
    comparison = sub.add_parser('compare', help='Compare native/reused outputs (agreement, not quality)')
    comparison.add_argument('--native-dir', type=Path, required=True)
    comparison.add_argument('--reused-dir', type=Path, required=True)
    comparison.add_argument('--output', type=Path, required=True)
    for child in sub.choices.values():
        child.add_argument('--verbose', action='store_true', help='Show traceback on failure')
    return root


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        if args.command == 'prepare':
            from .backend import prepare
            print(json.dumps(prepare(args.cache_dir), indent=2))
        elif args.command == 'analyze':
            from .backend import MLXBackend
            from .pipeline import analyze
            result = analyze(args.input, args.output_dir, MLXBackend(args.cache_dir), embeddings=args.embeddings,
                             activations=args.activations, stems_dir=args.stems_dir, force=args.force)
            print(f"Wrote {args.output_dir / 'result.json'} ({len(result['sections'])} sections)")
        elif args.command == '_benchmark-pair':
            from .benchmark import run_pair
            run_pair(args.input, args.output_dir, args.cache_dir, args.stems_dir, args.artifacts)
        elif args.command == 'benchmark':
            from .benchmark import benchmark
            runs = benchmark(args.dataset, args.output_dir, args.cache_dir, artifacts=args.artifacts)
            print((args.output_dir / 'summary.txt').read_text())
            return 4 if any(r['status'] != 'success' for r in runs) else 0
        elif args.command in ('evaluate', 'compare'):
            if args.output.exists():
                raise AnalysisError('Evaluation output already exists; choose a new path')
            if args.command == 'evaluate':
                from .evaluation import evaluate
                report = evaluate(read_json(args.prediction), read_json(args.reference))
            else:
                from .comparison import compare
                report = compare(args.native_dir, args.reused_dir)
            args.output.parent.mkdir(parents=True, exist_ok=True)
            write_json(args.output, report)
            print(json.dumps(report, indent=2))
        return 0
    except Exception as exc:
        print(f'{type(exc).__name__}: {exc}', file=sys.stderr)
        if args.verbose:
            traceback.print_exc()
        return 2 if isinstance(exc, (AnalysisError, FileNotFoundError, json.JSONDecodeError)) else 3
