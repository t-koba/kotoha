import hashlib
import io
import unittest
from unittest.mock import patch

import hy_mt3_audit as audit


class HyMt3AuditTests(unittest.TestCase):
    def test_stream_hashes_incrementally_and_rejects_mismatches(self):
        data = b"synthetic stream"
        sha256 = hashlib.sha256(data).hexdigest()
        with patch.object(audit, "CHUNK_SIZE", 4):
            self.assertEqual(audit.verify_stream(io.BytesIO(data), len(data), sha256),
                             (len(data), sha256))
        for body, error in ((data[:-1], "before the pinned size"),
                            (data + b"xx", "exceeds the pinned size"),
                            (b"!" + data[1:], "SHA-256")):
            with self.subTest(error=error):
                with io.BytesIO(body) as stream:
                    with self.assertRaisesRegex(audit.AuditError, error):
                        audit.verify_stream(stream, len(data), sha256)
                    self.assertLessEqual(stream.tell(), len(data) + 1)

    def test_eos_marker_matches_pinned_first_party_eos(self):
        self.assertEqual(audit.EOS_TOKEN, "<｜hy_place▁holder▁no▁2｜>")
        self.assertEqual(audit.END_MARKER, audit.EOS_TOKEN)

    def test_metadata_requires_exact_revision_repository_architecture_eos_and_template_bytes(self):
        template = "synthetic ｜ template\n"
        gguf = {"architecture": audit.ARCHITECTURE, "chat_template": template,
                "eos_token": audit.EOS_TOKEN}
        metadata = {"sha": audit.REVISION, "id": audit.REPO, "modelId": audit.REPO,
                    "gguf": gguf}
        with patch.object(audit, "TEMPLATE_SHA256", hashlib.sha256(template.encode()).hexdigest()):
            self.assertEqual(audit.verified_template(metadata), template)
            # Repository fields are validated when present but not required for the pin.
            self.assertEqual(audit.verified_template({"sha": audit.REVISION, "gguf": gguf}),
                             template)
            for altered, error in (
                ({**metadata, "sha": "different"}, "revision"),
                ({**metadata, "id": "different", "modelId": "different"}, "repository"),
                ({**metadata, "id": "different"}, "repository"),
                ({**metadata, "modelId": "different"}, "repository"),
                ({**metadata, "gguf": {**gguf, "architecture": "different"}}, "architecture"),
                ({**metadata, "gguf": {**gguf, "eos_token": "different"}}, "eos_token"),
                ({**metadata, "gguf": {k: v for k, v in gguf.items() if k != "eos_token"}},
                 "eos_token"),
                ({**metadata, "gguf": {**gguf, "chat_template": template.strip()}}, "SHA-256"),
                ({**metadata, "gguf": {"architecture": audit.ARCHITECTURE,
                                        "eos_token": audit.EOS_TOKEN}}, "SHA-256"),
            ):
                with self.subTest(error=error), self.assertRaisesRegex(audit.AuditError, error):
                    audit.verified_template(altered)

    def synthetic_renderer(self, *, messages, add_generation_prompt, escape_end=False):
        self.assertTrue(add_generation_prompt)
        self.assertEqual([message["role"] for message in messages], ["system", "user"])
        self.assertEqual(messages[0]["content"], audit.TRUSTED)
        source = messages[1]["content"]
        if escape_end:
            source = source.replace(audit.END_MARKER, "[escaped]")
        return audit.TRUSTED + audit.USER_MARKER + source + audit.END_MARKER + audit.ASSISTANT_MARKER

    def test_report_identifies_verbatim_source_without_emitting_content(self):
        report = audit.template_report(self.synthetic_renderer)
        self.assertEqual(report, {
            "scope": "Template-level only, not Kotoha host proof: Kotoha has no demonstrated "
                     "host serializer. No inference or adoption claim.",
            "clean_system_and_source_in_separate_roles": True,
            "adversarial_source_verbatim_in_clean_user_slot": True,
            "source_delimiters_pass_through_verbatim": True,
            "verbatim_source_delimiters_by_marker": {"user": True, "assistant": True, "end": True},
        })

    def test_report_does_not_mistake_template_end_tag_for_source_end_tag(self):
        report = audit.template_report(lambda **kw: self.synthetic_renderer(**kw, escape_end=True))
        self.assertFalse(report["adversarial_source_verbatim_in_clean_user_slot"])
        self.assertFalse(report["source_delimiters_pass_through_verbatim"])
        self.assertEqual(report["verbatim_source_delimiters_by_marker"],
                         {"user": True, "assistant": True, "end": False})

    def test_report_rejects_a_control_with_system_content_inside_user_role(self):
        def merged(**kwargs):
            return audit.USER_MARKER + self.synthetic_renderer(**kwargs)

        with self.assertRaisesRegex(audit.AuditError, "separate roles"):
            audit.template_report(merged)


if __name__ == "__main__":
    unittest.main()
