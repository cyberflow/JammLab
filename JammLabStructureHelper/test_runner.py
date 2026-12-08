import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
import uuid

spec = importlib.util.spec_from_file_location('structure_runner', Path(__file__).with_name('runner.py'))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / 'models').mkdir()
        (self.root / 'models/model.bin').write_bytes(b'model')
        (self.root / 'helper-manifest.json').write_text(json.dumps(dict(
            protocolVersion=2, helperVersion='2', model='test',
            modelFiles={'model.bin': hashlib.sha256(b'model').hexdigest()})))
        self.job = self.root / str(uuid.uuid4())
        self.job.mkdir()
        ((self.job / 'audio.wav').resolve()).write_bytes(b'audio')
        self.request = dict(protocolVersion=2, jobID=self.job.name, audioRelativePath='audio.wav')
        self.write_request()

    def write_request(self):
        (self.job / 'request.json').write_text(json.dumps(self.request))

    def test_complete_transaction_and_writable_cache(self):
        def analyze(audio, output, backend, **kwargs):
            self.assertTrue(kwargs['embeddings'])
            self.assertEqual(audio, (self.job / 'audio.wav').resolve())
            self.assertEqual(backend, self.root / 'models')
            self.assertTrue(Path(runner.os.environ['NUMBA_CACHE_DIR']).is_relative_to(self.job.resolve()))
            output.mkdir()
            (output / 'result.json').write_text('{}')
        runner.execute_job(self.job, root=self.root, backend_factory=lambda path: path, analyze_fn=analyze, group_fn=lambda output: self.assertTrue((output / 'result.json').exists()))
        self.assertEqual(json.loads((self.job / 'status.json').read_text())['phase'], 'completed')
        self.assertEqual(json.loads((self.job / 'result.json').read_text())['jobID'], self.job.name)

    def test_failure_does_not_publish_completion(self):
        def fail(*args, **kwargs):
            raise ValueError('inference failed')
        with self.assertRaises(ValueError):
            runner.execute_job(self.job, root=self.root, backend_factory=lambda path: path, analyze_fn=fail)
        self.assertEqual(json.loads((self.job / 'status.json').read_text())['phase'], 'failed')
        self.assertFalse((self.job / 'result.json').exists())

    def test_grouping_failure_does_not_publish_success(self):
        def analyze(audio, output, backend, **kwargs):
            output.mkdir()
            (output / 'result.json').write_text('{}')
        def fail(output):
            raise ValueError('incompatible embeddings')
        with self.assertRaisesRegex(ValueError, 'incompatible embeddings'):
            runner.execute_job(self.job, root=self.root, backend_factory=lambda path: path,
                               analyze_fn=analyze, group_fn=fail)
        self.assertEqual(json.loads((self.job / 'status.json').read_text())['phase'], 'failed')
        self.assertFalse((self.job / 'result.json').exists())

    def test_corrupt_or_missing_model_rejected_without_inference(self):
        (self.root / 'models/model.bin').write_bytes(b'wrong')
        with self.assertRaisesRegex(ValueError, 'Corrupt'):
            runner.validate_bundle(self.root)
        (self.root / 'models/model.bin').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing'):
            runner.validate_bundle(self.root)

    def test_protocol_and_identity_rejected(self):
        for key, value in [('protocolVersion', 99), ('jobID', 'other')]:
            original = self.request[key]
            self.request[key] = value
            self.write_request()
            with self.assertRaises(ValueError):
                runner.execute_job(self.job, root=self.root)
            self.request[key] = original

    def test_path_escape_and_symlink_rejected(self):
        outside = self.root / 'outside.wav'
        outside.write_bytes(b'audio')
        (self.job / 'link.wav').symlink_to(outside)
        for value in ['../outside.wav', str(outside), 'link.wav']:
            with self.assertRaises(ValueError):
                runner.owned_path(self.job, value)


class NativeRecordTests(unittest.TestCase):
    def test_post_signing_hashes_are_refreshed_without_disabling_checks(self):
        import base64
        import csv
        spec = importlib.util.spec_from_file_location('finalize_structure_bundle', Path(__file__).parent.parent / 'scripts/finalize_structure_bundle.py')
        finalizer = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(finalizer)
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            root = bundle / '_internal'
            native = root / 'mlx_audio_io/native.so'
            native.parent.mkdir(parents=True)
            native.write_bytes(b'new signature')
            record = root / 'mlx_audio_io-1.0.dist-info/RECORD'
            record.parent.mkdir()
            record.write_text('mlx_audio_io/native.so,sha256=old,3\n')
            finalizer.finalize(bundle)
            with record.open() as stream:
                row = next(csv.reader(stream))
            expected = base64.urlsafe_b64encode(hashlib.sha256(b'new signature').digest()).decode().rstrip('=')
            self.assertEqual(row, ['mlx_audio_io/native.so', 'sha256=' + expected, '13'])


if __name__ == '__main__':
    unittest.main()
