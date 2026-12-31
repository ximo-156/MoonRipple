#!/usr/bin/env python3
"""Boundary checks for the compiler version gate used by CI."""
import unittest
from io import StringIO
from unittest.mock import patch

from check_toolchain import main, meets_minimum


class CompilerRequirementTests(unittest.TestCase):
    def test_rejects_old_prerelease_and_unrecognized_versions(self):
        for output in (
            "v0.10.21+06da1ed44 (2026-11-16)",
            "v1.0.0-alpha1",
            "v1.0.0-beta2",
            "v1.0.0-rc0",
            "v1.0.0-rc1+3c0520448 (2026-11-26)",
            "moonc v1.0.0-rc1",
            "1.0.0-rc.1",
            "v1.0.0-rc2",
            "1.0.0-rc.2+build.8",
            "v1.0.0-rc3x",
            "v1.0.0-rc..3",
            "v1.0.0-rc3+..",
            "v1.0.0-rc3+.build",
            "v1.0.0-rc3+build.",
            "v1.0.0-rc3+build..8",
            "v1.0.1-rc..3",
            "v1.0.1-.rc3",
            "v1.0.1-rc3.",
            "v1.0.0-dev",
            "v1.0.0-rc",
            "moon 0.1.20261126",
            "v1.0",
            "unknown",
            "",
        ):
            with self.subTest(output=output):
                self.assertFalse(meets_minimum(output))

    def test_accepts_minimum_stable_and_newer_compilers(self):
        for output in (
            "v1.0.0-rc3+build.8 (2026-12-30)",
            "moonc v1.0.0-rc3",
            "1.0.0-rc.3",
            "v1.0.0-rc.3+build.9",
            "v1.0.0-rc.3+build-x.8",
            "v1.0.1-alpha.beta.3+build.9",
            "v1.0.0-rc10",
            "v1.0.0",
            "v1.0.1",
            "v1.1.0-beta1",
            "v2.0.0",
        ):
            with self.subTest(output=output):
                self.assertTrue(meets_minimum(output))

    @patch("check_toolchain.subprocess.run")
    def test_main_reports_minimum_for_old_compiler(self, run):
        run.return_value.stdout = "v1.0.0-rc2\n"
        run.return_value.stderr = ""
        with patch("sys.stderr", new_callable=StringIO) as stderr:
            self.assertEqual(main(), 1)
        self.assertEqual(
            stderr.getvalue(), "Required moonc >= 1.0.0-rc3; found: v1.0.0-rc2\n"
        )

    @patch("check_toolchain.subprocess.run")
    def test_main_accepts_minimum_on_stderr(self, run):
        run.return_value.stdout = ""
        run.return_value.stderr = "moonc v1.0.0-rc3\n"
        with patch("sys.stdout", new_callable=StringIO) as stdout:
            self.assertEqual(main(), 0)
        self.assertEqual(
            stdout.getvalue(), "Compiler requirement satisfied: moonc v1.0.0-rc3\n"
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
