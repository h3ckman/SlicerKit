# SPDX-License-Identifier: MPL-2.0
"""The scoreboard's page and data, from the reports of two engines."""
import csv
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

BUILD = pathlib.Path(__file__).resolve().parents[2] / "scoreboard/build.py"


def report(engine, name, version, platform, outcome="passed"):
    return {
        "engine": {"id": engine, "name": name, "version": version, "revision": 1}, "platform": platform,
        "date": "2026-12-28T12:00:00Z", "kitVersion": "0.7.0",
        "checks": [{"id": "slice.result", "outcome": outcome, "seconds": 0.5}],
        "fixtures": [{"fixture": "cube_20mm", "profile": "generic", "triangles": 12, "sliceSeconds": 0.1, "layers": 100,
                      "moves": 5867, "extrudedMillimeters": 1468.3, "filamentMillimeters": 1468.3, "filamentGrams": 4.38,
                      "estimatedSeconds": 2337, "gcodeBytes": 222822, "normalizedSHA256": "a" * 64}],
    }


class ScoreboardTest(unittest.TestCase):
    def test_every_engine_and_platform_has_its_rows(self):
        reports = [report("orcaslicer", "OrcaSlicer", "2.5.4", "iOS Simulator 27.2 arm64"),
                   report("prusaslicer", "PrusaSlicer", "3.0.0-beta1", "iOS Simulator 27.2 arm64"),
                   report("prusaslicer", "PrusaSlicer", "3.0.0-beta1", "macOS 27.3 arm64", outcome="failed")]
        with tempfile.TemporaryDirectory() as folder:
            results, out = pathlib.Path(folder, "results"), pathlib.Path(folder, "out")
            results.mkdir()
            for index, document in enumerate(reports):
                (results / f"{index}.json").write_text(json.dumps(document), encoding="utf-8")
            subprocess.run([sys.executable, str(BUILD), "--results", str(results), "--out", str(out)],
                           check=True, capture_output=True)
            page = (out / "index.html").read_text(encoding="utf-8")
            with open(out / "fixtures.csv", newline="", encoding="utf-8") as file:
                rows = [(row["engine"], row["version"], row["platform"], row["checks_passed"]) for row in csv.DictReader(file)]
        self.assertEqual(page.count("<td>PrusaSlicer</td>"), 2)
        self.assertEqual(page.count("<td>OrcaSlicer</td>"), 1)
        self.assertEqual(page.count(">fails</span>"), 1)
        self.assertEqual(rows, [("orcaslicer", "2.5.4", "iOS Simulator 27.2 arm64", "True"),
                                ("prusaslicer", "3.0.0-beta1", "iOS Simulator 27.2 arm64", "True"),
                                ("prusaslicer", "3.0.0-beta1", "macOS 27.3 arm64", "False")])


if __name__ == "__main__":
    unittest.main()
