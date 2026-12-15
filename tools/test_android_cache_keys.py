"""Regression tests for the Android Gradle cache-key lifecycle in CI."""
import re
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "ci.yml"
SAVE_ACTION = "actions/cache/save@"
RESTORE_ACTION = "actions/cache/restore@"
PARTIAL_SUFFIX = "-partial-${{ github.run_id }}-${{ github.run_attempt }}"

CACHES = (
    ("dependency", "gradle-deps-cache", "~/.gradle/caches",
     ("kotoha-gradle-deps-v2-${{ runner.os }}-3.47.9-",
      "kotoha-gradle-deps-${{ runner.os }}-3.47.9-",
      "setup-java-${{ runner.os }}-x64-gradle-")),
    ("wrapper", "gradle-wrapper-cache", "~/.gradle/wrapper",
     ("kotoha-gradle-wrapper-${{ runner.os }}-3.47.9-",
      "setup-java-${{ runner.os }}-x64-gradle-wrapper-")),
)


def _steps(text):
    """Split workflow text into lightweight step blocks, without PyYAML."""
    current = None
    for line in text.splitlines():
        if re.match(r"^\s+- name:\s", line):
            if current is not None:
                yield current
            current = {"name": line.split(":", 1)[1].strip(), "lines": [line]}
        elif current is not None:
            current["lines"].append(line)
    if current is not None:
        yield current


def _field(step, name):
    values = [
        line.split(":", 1)[1].strip()
        for line in step["lines"]
        if re.match(r"^\s*" + name + r":\s", line)
    ]
    if len(values) != 1:
        raise AssertionError(
            f"{step['name']}: expected exactly one '{name}:' field, got {values!r}"
        )
    if values[0] == ">-":
        start = step["lines"].index(f"        {name}: >-") + 1
        parts = []
        for line in step["lines"][start:]:
            if not line.startswith("          "):
                break
            parts.append(line.strip())
        return " ".join(parts)
    return values[0].strip("'\"")


class AndroidCacheKeyLifecycleTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = WORKFLOW.read_text(encoding="utf-8")
        cls.steps = list(_steps(cls.text))

    def _step(self, name, action):
        found = [
            step for step in self.steps
            if step["name"] == name
            and any(action in line for line in step["lines"])
        ]
        self.assertEqual(
            len(found), 1,
            f"expected exactly one {action.strip()} step named {name!r}, "
            f"found {len(found)}: {[step['name'] for step in found]}",
        )
        return found[0]

    def _save_steps(self):
        return [
            step for step in self.steps
            if any(SAVE_ACTION in line for line in step["lines"])
        ]

    def test_no_save_step_uses_always_guard(self):
        for step in self._save_steps():
            self.assertNotIn(
                "always()", _field(step, "if"),
                f"{step['name']}: actions/cache/save must not use always(); "
                "a failed resolution must not write the exact primary key",
            )

    def test_cache_save_order(self):
        names = [step["name"] for step in self.steps]
        positions = [names.index(name) for name in (
            "Save Gradle wrapper cache",
            "Save partial Gradle wrapper cache",
            "Boot API-35 Android Emulator",
            "Check privacy, model import, and draft save on Android Emulator",
            "Check protected-key provider on API-35 Android Emulator",
            "Stop Android Emulator",
            "Save Gradle dependency cache",
            "Save partial Gradle dependency cache",
            "Write sanitized Android CI stage summary",
        )]
        self.assertEqual(positions, sorted(positions))

    def test_success_primary_and_failure_partial_saves(self):
        for kind, step_id, path, restore_prefixes in CACHES:
            with self.subTest(cache=kind):
                primary = self._step(f"Save Gradle {kind} cache", SAVE_ACTION)
                partial = self._step(f"Save partial Gradle {kind} cache", SAVE_ACTION)
                primary_expr = f"${{{{ steps.{step_id}.outputs.cache-primary-key }}}}"
                guard = (
                    f"steps.{step_id}.outputs.cache-matched-key != "
                    f"steps.{step_id}.outputs.cache-primary-key"
                )

                for step, status in ((primary, "success()"), (partial, "failure()")):
                    condition = _field(step, "if")
                    required = [status]
                    if kind == "dependency":
                        if step is primary:
                            required.extend([
                                "steps.android-existing-instrumentation.outcome == 'success'",
                                "steps.android-protected-key-test.outcome == 'success'",
                            ])
                        required.extend([
                            f"steps.{step_id}.outcome == 'success'",
                            f"steps.{step_id}.outputs.cache-primary-key != ''",
                        ])
                    self.assertEqual(condition, " && ".join([*required, guard]))
                    self.assertEqual(
                        _field(step, "path"), path,
                        f"{step['name']}: expected cache path {path!r}",
                    )

                self.assertEqual(
                    _field(primary, "key"), primary_expr,
                    f"{primary['name']}: success must write exactly {primary_expr!r}",
                )
                partial_key = _field(partial, "key")
                self.assertEqual(
                    partial_key, primary_expr + PARTIAL_SUFFIX,
                    f"{partial['name']}: failure must write {primary_expr + PARTIAL_SUFFIX!r}, "
                    f"got {partial_key!r}",
                )
                for discriminator in ("github.run_id", "github.run_attempt"):
                    self.assertIn(
                        discriminator, partial_key,
                        f"{partial['name']}: partial key lacks {discriminator}: {partial_key!r}",
                    )
                self.assertNotEqual(
                    partial_key, primary_expr,
                    f"{partial['name']}: partial key can occupy the exact primary key",
                )
                self.assertTrue(
                    partial_key.startswith(primary_expr + "-partial-"),
                    f"{partial['name']}: partial key does not extend the primary key prefix",
                )

                restore = self._step(f"Restore Gradle {kind} cache", RESTORE_ACTION)
                unsigned = self._step(restore["name"] + " for Android release", RESTORE_ACTION)
                key = _field(restore, "key")
                self.assertTrue(key.startswith(restore_prefixes[0] + "${{ hashFiles("))
                self.assertEqual(_field(unsigned, "key"), key)
                for step in (restore, unsigned):
                    self.assertEqual(_field(step, "path"), path)
                    start = step["lines"].index("          restore-keys: |") + 1
                    prefixes = step["lines"][start:start + len(restore_prefixes)]
                    self.assertEqual(tuple(line.strip() for line in prefixes), restore_prefixes)


if __name__ == "__main__":
    unittest.main()
