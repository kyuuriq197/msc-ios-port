import sys
import tempfile
import unittest
from pathlib import Path

VALIDATOR_DIRECTORY = Path(__file__).resolve().parents[1] / "src" / "GameValidator"
sys.path.insert(0, str(VALIDATOR_DIRECTORY))

from validate_install import extract_unity_versions, validate_installation


class ValidateInstallationTests(unittest.TestCase):
    def test_extracts_unique_unity_versions(self):
        self.assertEqual(
            extract_unity_versions(b"player 5.0.0f4 and repeated 5.0.0f4"),
            ["5.0.0f4"],
        )

    def test_reports_missing_installation_files(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            report = validate_installation(temporary_directory)

        self.assertFalse(report["complete"])
        self.assertIn(
            "required_file_missing",
            {issue["code"] for issue in report["issues"]},
        )
        self.assertEqual(report["managed_assemblies"], [])

    def test_reports_missing_root(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            missing_root = Path(temporary_directory) / "not-installed"
            report = validate_installation(missing_root)

        self.assertFalse(report["complete"])
        self.assertEqual(report["issues"][0]["code"], "game_root_missing")


if __name__ == "__main__":
    unittest.main()
