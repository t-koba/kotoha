"""Offline unit tests for the exact-version Maven POM license collector."""

import json
import sys
import tempfile
import hashlib
import unittest
import urllib.error
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from tools.android_pom_licenses import (
    collect,
    collect_one,
    coordinate_path,
    load_coordinates,
    matches_identity,
    parse_pom,
    pom_url,
)

ONE_LICENSE = b"""<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>androidx.activity</groupId>
  <artifactId>activity</artifactId>
  <version>1.9.3</version>
  <licenses>
    <license>
      <name>Apache License 2.0</name>
      <url>https://www.apache.org/licenses/LICENSE-2.0</url>
    </license>
  </licenses>
</project>
"""

TWO_LICENSES = b"""<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>org.example</groupId>
  <artifactId>demo</artifactId>
  <version>1.0.0</version>
  <licenses>
    <license><name>MIT</name><url>https://opensource.org/licenses/MIT</url></license>
    <license><name>Apache-2.0</name><url>https://www.apache.org/licenses/LICENSE-2.0</url></license>
  </licenses>
</project>
"""

NO_LICENSES = b"""<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>org.example</groupId>
  <artifactId>nolicense</artifactId>
  <version>2.0.0</version>
</project>
"""

NO_NAMESPACE = b"""<project><groupId>g</groupId><artifactId>a</artifactId><version>1</version>
<licenses><license><name>N</name><url>U</url></license></licenses></project>
"""

EMPTY_ENTRY = b"""<project><groupId>g</groupId><artifactId>a</artifactId><version>1</version>
<licenses><license/></licenses></project>
"""

MIXED_ENTRIES = b"""<project><groupId>g</groupId><artifactId>a</artifactId><version>1</version>
<licenses><license/>
<license><name>MIT</name><url>https://example.invalid/mit</url></license>
</licenses></project>
"""


class ParsePomTest(unittest.TestCase):
    def test_single_namespaced_license(self):
        parsed = parse_pom(ONE_LICENSE)
        self.assertEqual(parsed["group_id"], "androidx.activity")
        self.assertEqual(parsed["artifact_id"], "activity")
        self.assertEqual(parsed["version"], "1.9.3")
        self.assertTrue(parsed["has_licenses"])
        self.assertEqual(
            parsed["licenses"],
            [
                {
                    "name": "Apache License 2.0",
                    "url": "https://www.apache.org/licenses/LICENSE-2.0",
                }
            ],
        )

    def test_two_namespaced_licenses_preserve_order(self):
        parsed = parse_pom(TWO_LICENSES)
        self.assertTrue(parsed["has_licenses"])
        self.assertEqual(
            parsed["licenses"],
            [
                {"name": "MIT", "url": "https://opensource.org/licenses/MIT"},
                {
                    "name": "Apache-2.0",
                    "url": "https://www.apache.org/licenses/LICENSE-2.0",
                },
            ],
        )

    def test_missing_licenses_element_is_not_collected(self):
        parsed = parse_pom(NO_LICENSES)
        self.assertEqual(parsed["licenses"], [])
        self.assertFalse(parsed["has_licenses"])

    def test_empty_license_entry_is_not_collected(self):
        parsed = parse_pom(EMPTY_ENTRY)
        self.assertEqual(parsed["licenses"], [])
        self.assertFalse(parsed["has_licenses"])

    def test_empty_entry_alongside_usable_entry_is_dropped(self):
        parsed = parse_pom(MIXED_ENTRIES)
        self.assertTrue(parsed["has_licenses"])
        self.assertEqual(
            parsed["licenses"],
            [{"name": "MIT", "url": "https://example.invalid/mit"}],
        )

    def test_no_namespace_parses(self):
        parsed = parse_pom(NO_NAMESPACE)
        self.assertTrue(parsed["has_licenses"])
        self.assertEqual(parsed["licenses"], [{"name": "N", "url": "U"}])

    def test_malformed_xml_raises(self):
        with self.assertRaises(ValueError):
            parse_pom(b"<project><unclosed>")
        with self.assertRaises(ValueError):
            parse_pom(b"")
        with self.assertRaises(ValueError):
            parse_pom(b"<other/>")

    def test_identity_match_and_mismatch(self):
        parsed = parse_pom(ONE_LICENSE)
        self.assertTrue(
            matches_identity(parsed, "androidx.activity", "activity", "1.9.3")
        )
        self.assertFalse(
            matches_identity(parsed, "androidx.activity", "activity", "1.9.2")
        )
        self.assertFalse(
            matches_identity(parsed, "androidx.other", "activity", "1.9.3")
        )

    def test_parent_fallback_identity(self):
        data = (
            b"<project><modelVersion>4.0.0</modelVersion>"
            b"<parent><groupId>g</groupId><version>1</version></parent>"
            b"<artifactId>a</artifactId>"
            b"<licenses><license><name>N</name></license></licenses></project>"
        )
        parsed = parse_pom(data)
        self.assertEqual(parsed["group_id"], "g")
        self.assertEqual(parsed["version"], "1")
        self.assertTrue(matches_identity(parsed, "g", "a", "1"))


class CoordinatePathTest(unittest.TestCase):
    def test_group_dots_become_slashes(self):
        self.assertEqual(
            coordinate_path("androidx.activity", "activity", "1.9.3"),
            "androidx/activity/activity/1.9.3/activity-1.9.3.pom",
        )

    def test_pom_url_joins_root(self):
        self.assertEqual(
            pom_url(
                "https://repo1.maven.org/maven2/",
                "com.google.guava",
                "listenablefuture",
                "1.0",
            ),
            "https://repo1.maven.org/maven2/com/google/guava/listenablefuture/1.0/listenablefuture-1.0.pom",
        )

    def test_invalid_coordinates_rejected(self):
        with self.assertRaises(ValueError):
            coordinate_path("", "a", "1")
        with self.assertRaises(ValueError):
            coordinate_path("g", "a/b", "1")
        with self.assertRaises(ValueError):
            coordinate_path("g", "a", "1:2")


class CoordinatesFileTest(unittest.TestCase):
    def _write(self, directory: Path, payload) -> Path:
        path = directory / "coords.json"
        path.write_text(json.dumps(payload), encoding="utf-8")
        return path

    def test_sorted_and_duplicates_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            path = self._write(
                directory,
                [
                    {"group": "b", "artifact": "a", "version": "1"},
                    {"group": "a", "artifact": "a", "version": "2"},
                ],
            )
            coords = load_coordinates(path)
            self.assertEqual(
                [(c["group"], c["artifact"]) for c in coords], [("a", "a"), ("b", "a")]
            )
            dup = self._write(
                directory,
                [
                    {"group": "a", "artifact": "a", "version": "1"},
                    {"group": "a", "artifact": "a", "version": "1"},
                ],
            )
            with self.assertRaises(ValueError):
                load_coordinates(dup)


def _http_404(url, **kwargs):
    raise urllib.error.HTTPError(url, 404, "Not Found", {}, None)


class CollectStatusTest(unittest.TestCase):
    def test_missing_when_all_roots_404(self):
        row = collect_one("g", "a", "9.9.9", ["https://r1.example", "https://r2.example"], fetcher=_http_404)
        self.assertEqual(row["status"], "missing")
        self.assertIsNone(row["repository"])
        self.assertEqual(row["licenses"], [])
        self.assertIsNone(row["sha256"])
        self.assertIsNone(row["response_sha256"])

    def test_ambiguous_when_no_licenses_element(self):
        row = collect_one(
            "org.example",
            "nolicense",
            "2.0.0",
            ["https://r1.example"],
            fetcher=lambda url: NO_LICENSES,
        )
        self.assertEqual(row["status"], "ambiguous")
        self.assertEqual(row["repository"], "https://r1.example")
        self.assertEqual(row["licenses"], [])
        self.assertIsNone(row["sha256"])
        self.assertEqual(row["response_sha256"], hashlib.sha256(NO_LICENSES).hexdigest())

    def test_ambiguous_when_identity_mismatch(self):
        row = collect_one(
            "org.example",
            "demo",
            "9.9.9",
            ["https://r1.example"],
            fetcher=lambda url: TWO_LICENSES,
        )
        self.assertEqual(row["status"], "ambiguous")
        self.assertEqual(row["licenses"], [])
        self.assertIsNone(row["sha256"])
        self.assertEqual(row["response_sha256"], hashlib.sha256(TWO_LICENSES).hexdigest())

    def test_collected_row_has_digest_and_licenses(self):
        row = collect_one(
            "androidx.activity",
            "activity",
            "1.9.3",
            ["https://r1.example"],
            fetcher=lambda url: ONE_LICENSE,
        )
        self.assertEqual(row["status"], "collected")
        self.assertEqual(row["repository"], "https://r1.example")
        self.assertEqual(len(row["licenses"]), 1)
        self.assertEqual(len(row["sha256"]), 64)
        self.assertEqual(row["response_sha256"], row["sha256"])

    def test_parse_failure_retains_response_digest(self):
        row = collect_one(
            "org.example",
            "broken",
            "1.0.0",
            ["https://r1.example"],
            fetcher=lambda url: b"<project><unclosed>",
        )
        self.assertEqual(row["status"], "fetch_error")
        self.assertIsNone(row["sha256"])
        self.assertEqual(
            row["response_sha256"],
            hashlib.sha256(b"<project><unclosed>").hexdigest(),
        )

    def test_fetch_error_status(self):
        def boom(url):
            raise OSError("network down")

        row = collect_one("g", "a", "1", ["https://r1.example"], fetcher=boom)
        self.assertEqual(row["status"], "fetch_error")
        self.assertIsNone(row["repository"])

    def test_rows_sorted(self):
        def fetcher(url):
            if "b/a/1" in url:
                return NO_LICENSES.replace(b"nolicense", b"a").replace(b"org.example", b"b").replace(b"2.0.0", b"1")
            return ONE_LICENSE

        coords = [
            {"group": "b", "artifact": "a", "version": "1"},
            {"group": "androidx.activity", "artifact": "activity", "version": "1.9.3"},
        ]
        rows = collect(coords, ["https://r1.example"], fetcher=fetcher)
        self.assertEqual(
            [(r["group"], r["artifact"]) for r in rows],
            [("androidx.activity", "activity"), ("b", "a")],
        )


if __name__ == "__main__":
    unittest.main()
