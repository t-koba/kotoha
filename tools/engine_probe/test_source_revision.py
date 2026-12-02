"""Configure the probe against a local stand-in for the upstream archive."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


PROBE = Path(__file__).parent


@unittest.skipUnless(shutil.which('cmake'), 'CMake is required for the offline configure test')
class SourceRevisionTest(unittest.TestCase):
    def test_only_the_explicit_matching_revision_reaches_fetchcontent(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, build = root / 'probe', root / 'build'
            source.mkdir()
            shutil.copyfile(PROBE / 'CMakeLists.txt', source / 'CMakeLists.txt')
            manifest = source / 'fixtures.json'
            pin = json.loads((PROBE / manifest.name).read_text(encoding='utf-8'))['files'][0]

            upstream = root / 'upstream'
            example = upstream / 'examples' / 'simple'
            example.mkdir(parents=True)
            (upstream / 'CMakeLists.txt').write_text(
                'file(WRITE "${CMAKE_BINARY_DIR}/upstream-revision.txt" "${LLAMA_BUILD_COMMIT}")\n',
                encoding='utf-8')
            (example / 'CMakeLists.txt').write_text(
                'add_executable(llama-simple EXCLUDE_FROM_ALL simple.c)\n', encoding='utf-8')
            (example / 'simple.c').touch()

            def configure(entry):
                manifest.write_text(json.dumps({'files': [entry]}), encoding='utf-8')
                # Select the probe's Android branch without cross-compiling or needing an SDK.
                return subprocess.run([
                    'cmake', '-S', str(source), '-B', str(build), '-DANDROID=ON',
                    '-DANDROID_ABI=x86_64', '-DANDROID_PLATFORM=android-35', '-DANDROID_STL=c++_static',
                    '-DFETCHCONTENT_FULLY_DISCONNECTED=ON',
                    f'-DFETCHCONTENT_SOURCE_DIR_LLAMA_CPP={upstream.as_posix()}',
                    '-DLLAMA_BUILD_COMMIT=ef40828',
                ], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)

            received = build / 'upstream-revision.txt'
            result = configure(pin)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(received.read_text(encoding='utf-8'), pin['revision'])
            received.unlink()

            for revision, diagnostic in (
                (None, 'revision is required'),
                (False, '40 lowercase hexadecimal characters'),
                (pin['revision'][:-1], '40 lowercase hexadecimal characters'),
                ('g' * 40, '40 lowercase hexadecimal characters'),
                ('0' * 40, 'revision does not match the archive URL'),
            ):
                with self.subTest(revision=revision):
                    entry = {**pin, 'revision': revision}
                    if revision is None:
                        del entry['revision']
                    result = configure(entry)
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn(diagnostic, ' '.join(result.stdout.split()))
                    self.assertFalse(received.exists(), 'invalid manifest reached the upstream project')
