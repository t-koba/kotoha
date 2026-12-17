"""Configure the probe against a local stand-in for the upstream archive."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


PROBE = Path(__file__).parent


@unittest.skipUnless(
    shutil.which('cmake') and shutil.which('git'),
    'CMake and Git are required for the offline configure test')
class SourceRevisionTest(unittest.TestCase):
    def test_archive_revision_is_explicit_and_ggml_does_not_inherit_checkout(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, build = root / 'tools' / 'engine_probe', root / 'build'
            source.mkdir(parents=True)
            module_dir = root / 'cmake'
            module_dir.mkdir()
            shutil.copyfile(
                (PROBE / '../../cmake/KotohaLlama.cmake').resolve(),
                module_dir / 'KotohaLlama.cmake')
            outer = root / 'outer'
            upstream = outer / 'vendor' / 'llama'
            example = upstream / 'examples' / 'simple'
            ggml = upstream / 'ggml'
            ggml_src = ggml / 'src'
            llama_src = upstream / 'src'
            example.mkdir(parents=True)
            ggml_src.mkdir(parents=True)
            llama_src.mkdir(parents=True)
            shutil.copyfile(PROBE / 'CMakeLists.txt', source / 'CMakeLists.txt')
            manifest = source / 'fixtures.json'
            pin = json.loads((PROBE / manifest.name).read_text(encoding='utf-8'))['files'][0]

            (upstream / 'CMakeLists.txt').write_text(
                'project(\"llama.cpp\" C CXX)\n'
                'set(GGML_BUILD_COMMIT ${LLAMA_BUILD_COMMIT})\n'
                'add_subdirectory(ggml)\n'
                'add_subdirectory(src)\n',
                encoding='utf-8')
            (ggml / 'CMakeLists.txt').write_text(
                'project(ggml C CXX)\n'
                'find_program(GIT_EXE NAMES git git.exe NO_CMAKE_FIND_ROOT_PATH)\n'
                'if(GIT_EXE)\n'
                '  execute_process(COMMAND ${GIT_EXE} rev-parse --short HEAD\n'
                '    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}\n'
                '    OUTPUT_VARIABLE GGML_BUILD_COMMIT\n'
                '    OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)\n'
                '  execute_process(COMMAND ${GIT_EXE} diff-index --quiet HEAD -- .\n'
                '    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}\n'
                '    RESULT_VARIABLE GGML_GIT_DIRTY ERROR_QUIET)\n'
                'endif()\n'
                'if(NOT GGML_BUILD_COMMIT)\n'
                '  set(GGML_BUILD_COMMIT "unknown")\n'
                'endif()\n'
                'if(DEFINED GGML_GIT_DIRTY AND GGML_GIT_DIRTY EQUAL 1)\n'
                '  set(GGML_BUILD_COMMIT "${GGML_BUILD_COMMIT}-dirty")\n'
                'endif()\n'
                'message(STATUS "ggml commit:  ${GGML_BUILD_COMMIT}")\n'
                'add_subdirectory(src)\n',
                encoding='utf-8')
            (llama_src / 'CMakeLists.txt').write_text(
                'configure_file(llama-version.h.in llama-version.h @ONLY)\n',
                encoding='utf-8')
            (llama_src / 'llama-version.h.in').write_text(
                '#pragma once\n#define LLAMA_COMMIT  \"@LLAMA_BUILD_COMMIT@\"\n',
                encoding='utf-8')
            (ggml_src / 'CMakeLists.txt').write_text(
                'configure_file(ggml-version.h.in ggml-version.h @ONLY)\n',
                encoding='utf-8')
            (ggml_src / 'ggml-version.h.in').write_text(
                '#pragma once\n#define GGML_VERSION "0.29.0"\n'
                '#define GGML_COMMIT  "@GGML_BUILD_COMMIT@"\n',
                encoding='utf-8')
            (example / 'CMakeLists.txt').write_text(
                'add_executable(llama-simple EXCLUDE_FROM_ALL simple.c)\n', encoding='utf-8')
            (example / 'simple.c').touch()

            subprocess.run(['git', '-C', str(outer), 'init'], check=True,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            subprocess.run(['git', '-C', str(outer), 'add', 'vendor/llama'], check=True,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            subprocess.run([
                'git', '-C', str(outer), '-c', 'user.name=Probe',
                '-c', 'user.email=probe@example.invalid', 'commit', '-m', 'fixture',
            ], check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            outer_revision = subprocess.run(
                ['git', '-C', str(outer), 'rev-parse', '--short', 'HEAD'], check=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout.strip()

            def configure(entry):
                manifest.write_text(json.dumps({'files': [entry]}), encoding='utf-8')
                # Select the probe's Android branch without cross-compiling or needing an SDK.
                return subprocess.run([
                    'cmake', '-S', str(source), '-B', str(build), '-DANDROID=ON',
                    '-DANDROID_ABI=x86_64', '-DANDROID_PLATFORM=android-35', '-DANDROID_STL=c++_static',
                    '-DFETCHCONTENT_FULLY_DISCONNECTED=ON',
                    f'-DFETCHCONTENT_SOURCE_DIR_LLAMA_CPP={upstream.as_posix()}',
                    '-DLLAMA_BUILD_COMMIT=ef40828', '-DGGML_BUILD_COMMIT=ef40828',
                ], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)

            llama_version = build / '_deps' / 'llama_cpp-build' / 'src' / 'llama-version.h'
            ggml_version = build / '_deps' / 'llama_cpp-build' / 'ggml' / 'src' / 'ggml-version.h'
            result = configure(pin)
            self.assertEqual(result.returncode, 0, result.stdout)
            llama_generated = llama_version.read_text(encoding='utf-8')
            self.assertIn(f'#define LLAMA_COMMIT  \"{pin["revision"]}\"', llama_generated)
            self.assertNotIn(outer_revision, llama_generated)
            generated = ggml_version.read_text(encoding='utf-8')
            self.assertIn(f'#define GGML_COMMIT  "{pin["revision"]}"', generated)
            self.assertNotIn(outer_revision, generated)
            self.assertIn(f'ggml commit:  {pin["revision"]}', result.stdout)
            llama_version.unlink()
            ggml_version.unlink()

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
                    self.assertFalse(llama_version.exists(), 'invalid manifest reached LLAMA metadata generation')
                    self.assertFalse(ggml_version.exists(), 'invalid manifest reached GGML metadata generation')
