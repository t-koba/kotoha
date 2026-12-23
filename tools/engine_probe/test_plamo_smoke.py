"""Small synthetic files test boundaries, NOT actual inference evidence."""
import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

import plamo_smoke


HEADER = struct.pack("<4sIQQ", b"GGUF", 3, 1, 1)
DECODED = b"main: decoded 2 tokens in 1.00 s, speed: 2.00 t/s\n"
PROMPT = plamo_smoke.CASES[0].prompt


class GeneratedSampleTest(unittest.TestCase):
    def test_exact_prompt_echo_is_stripped(self):
        stdout = PROMPT.encode() + "こんにちは、世界。\n".encode()
        self.assertEqual(plamo_smoke.generated_sample(stdout, DECODED, False, PROMPT),
                         "こんにちは、世界。")

    def test_echo_with_the_tokenizer_added_bos_is_stripped(self):
        stdout = ("<|plamo:bos|>".encode()
                  + PROMPT.encode() + "こんにちは、世界。\n".encode())
        self.assertEqual(plamo_smoke.generated_sample(stdout, DECODED, False, PROMPT),
                         "こんにちは、世界。")

    def test_output_without_echo_is_accepted(self):
        self.assertEqual(plamo_smoke.generated_sample("こんにちは。".encode(),
                                                      DECODED, False, PROMPT),
                         "こんにちは。")

    def test_english_target_requires_latin_answer(self):
        case = plamo_smoke.CASES[1]
        self.assertEqual(
            plamo_smoke.generated_sample(case.prompt.encode() + b"Hello, world.\n",
                                         DECODED, False, case.prompt, case.script),
            "Hello, world.")
        with self.assertRaises(RuntimeError):
            plamo_smoke.generated_sample(
                case.prompt.encode() + "こんにちは。".encode(),
                DECODED, False, case.prompt, case.script)

    def test_partial_prompt_echo_is_not_a_translation(self):
        case = plamo_smoke.CASES[1]
        partial = case.prompt[:len(case.prompt) // 2]
        self.assertTrue(plamo_smoke.LATIN.search(partial))
        with self.assertRaises(RuntimeError):
            plamo_smoke.generated_sample(partial.encode(), DECODED, False,
                                         case.prompt, case.script)

    def test_truncated_empty_undecoded_and_wrong_script_rejected(self):
        prompt = PROMPT.encode()
        for stdout, stderr, truncated in (
                (prompt, DECODED, True),
                (prompt, DECODED, False),
                (prompt + "こんにちは".encode(), b"", False),
                (prompt + b"Hello.\n", DECODED, False)):
            with self.subTest(stdout=stdout, stderr=stderr,
                              truncated=truncated), \
                    self.assertRaises(RuntimeError):
                plamo_smoke.generated_sample(stdout, stderr, truncated, PROMPT)


class FixtureTest(unittest.TestCase):
    def test_acceptance_binds_to_verified_terms(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            contents = {
                "LICENSE/en": b"terms",
                "LICENSE/ja": b"terms-ja",
                plamo_smoke.MODEL: HEADER,
            }
            pins = []
            for key, data in contents.items():
                digest = hashlib.sha256(data).hexdigest()
                (root / digest).write_bytes(data)
                pins.append({"name": key, "size": len(data), "sha256": digest})
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"files": pins}))
            with patch.object(plamo_smoke, "MANIFEST", manifest):
                with self.assertRaisesRegex(RuntimeError, "acceptance"):
                    plamo_smoke.verify_fixtures(root, "0" * 64)
                model = plamo_smoke.verify_fixtures(root, pins[0]["sha256"])
            self.assertEqual(model.name, pins[2]["sha256"])


if __name__ == "__main__":
    unittest.main()
