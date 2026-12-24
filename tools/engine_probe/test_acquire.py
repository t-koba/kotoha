"""Acquisition preflight tests use no network or user files."""
from contextlib import redirect_stderr
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import acquire


class AcquireTest(unittest.TestCase):
    def test_missing_manifest_is_reported_before_creating_download_directory(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = root / 'missing-manifest.json'
            downloads = root / 'downloads'
            output = io.StringIO()
            with patch.object(acquire.smoke, 'MANIFEST', manifest):
                with redirect_stderr(output):
                    with self.assertRaises(SystemExit) as raised:
                        acquire.acquire(downloads, 'unused', 1)

            self.assertEqual(raised.exception.code, 1)
            self.assertEqual(output.getvalue(),
                             'Required pinned fixture manifest is missing.\n')
            self.assertNotIn(str(manifest), output.getvalue())
            self.assertFalse(downloads.exists())


if __name__ == '__main__':
    unittest.main()
