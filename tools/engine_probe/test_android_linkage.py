"""Synthetic, bounded parser tests; no native binary or raw output is retained."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import android_linkage


READELF = b'''ELF Header:
  Class:                             ELF64
  Machine:                           Advanced Micro Devices X86-64
Program Headers:
  INTERP         0x0000000000000350 0x0000000000000350 0x0000000000000350
                 [Requesting program interpreter: /system/bin/linker64]
Dynamic section at offset 0x0000000000000400 contains 4 entries:
  0x0000000000000001 (NEEDED)             Shared library: [libc.so]
  0x0000000000000001 (NEEDED)             Shared library: [libm.so]
'''


class AndroidLinkageTest(unittest.TestCase):
    def test_normalizes_only_class_machine_interpreter_and_needed(self):
        self.assertEqual(android_linkage.parse_readelf(READELF, 8192), {
            'class': 'ELF64',
            'machine': 'Advanced Micro Devices X86-64',
            'interpreter': '/system/bin/linker64',
            'needed': ['libc.so', 'libm.so'],
        })

    def test_incomplete_ambiguous_and_malformed_records_fail_closed(self):
        for raw in (
            b'',
            READELF + b'\x00',
            READELF.replace(b'Class:                             ELF64\n', b''),
            READELF.replace(b'Machine:                           Advanced Micro Devices X86-64\n', b''),
            READELF.replace(b'[Requesting program interpreter: /system/bin/linker64]', b''),
            READELF.replace(b'libc.so', b'../private.so'),
            READELF.replace(b'libm.so', b'libc.so'),
            READELF.replace(b'(NEEDED)', b'(NEEDED-BAD)'),
            READELF.replace(b'/system/bin/linker64', b'/system/../private/linker64'),
        ):
            with self.subTest(raw=raw), self.assertRaises(ValueError):
                android_linkage.parse_readelf(raw, 8192)
        with self.assertRaisesRegex(ValueError, 'byte bound'):
            android_linkage.parse_readelf(READELF, len(READELF) - 1)

    def test_writes_bounded_digest_bound_json_without_readelf_text(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            executable = root / 'llama-simple'
            executable.write_bytes(b'synthetic executable')
            output = root / 'android-linkage.json'
            report = {
                'schema_version': 1,
                'source': 'llvm-readelf -h -l -d',
                'executable': {'size_bytes': executable.stat().st_size,
                               'sha256': hashlib.sha256(b'synthetic executable').hexdigest()},
                'elf': android_linkage.parse_readelf(READELF, 8192),
            }
            android_linkage._write_report(output, report, 8192)
            payload = output.read_bytes()
            self.assertLessEqual(len(payload), 8192)
            self.assertNotIn(b'0x0000000000000350', payload)
            self.assertNotIn(b'ELF Header:', payload)
            self.assertEqual(json.loads(payload), report)
            with self.assertRaisesRegex(ValueError, 'already exists'):
                android_linkage._write_report(output, report, 8192)
            with self.assertRaisesRegex(ValueError, 'byte bound'):
                android_linkage._write_report(root / 'too-large.json', report, 1)


if __name__ == '__main__':
    unittest.main()
