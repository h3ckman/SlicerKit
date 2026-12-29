# SPDX-License-Identifier: MPL-2.0
"""What the workflows decide about engines: python3 -m unittest discover -s scripts/ci/tests"""
import ast
import http.client
import json
import re
import shutil
import subprocess
import sys
import unittest
import unittest.mock

from support import ORCA, PRUSA, ROOT, RepositoryTest, sha256

import engines


class ListTests(RepositoryTest):
    def test_this_repositorys_list_matches_its_package_and_locks(self):
        found = engines.load(ROOT)
        self.assertEqual([e.id for e in found], ["orca", "prusa"])
        package = (ROOT / "Package.swift").read_text(encoding="utf-8")
        for engine in found:
            self.assertIn(f'engine("engines/{engine.id}", binary: "{engine.binary}", product: "{engine.product}"', package)
            self.assertTrue((engine.folder / engine.golden_results).is_file(), engine.golden_results)
            for slice_name in engine.slices:
                self.assertIn(slice_name, engine.lock["fork"]["core"])
            packaging = (engine.folder / "scripts/package-xcframework.sh").read_text(encoding="utf-8")
            self.assertIn(f"for slice in {' '.join(engine.slices)}; do", packaging)

    def test_only_prusas_engine_leaves_new_cores_to_a_person(self):
        self.assertEqual({e.id: e.merge_new_cores for e in engines.load(ROOT)}, {"orca": True, "prusa": False})

    def test_a_missing_or_unknown_field_is_an_error_that_names_it(self):
        self.entries({k: v for k, v in ORCA.items() if k != "slices"})
        with self.assertRaisesRegex(engines.EngineError, "slices"):
            engines.load(self.root)
        self.entries(dict(ORCA, merge=True))
        with self.assertRaisesRegex(engines.EngineError, "merge"):
            engines.load(self.root)

    def test_an_unknown_slice_and_a_repeated_engine_are_errors(self):
        self.entries(dict(ORCA, slices=["ios", "android"]))
        with self.assertRaisesRegex(engines.EngineError, "android"):
            engines.load(self.root)
        self.entries(ORCA, ORCA)
        with self.assertRaisesRegex(engines.EngineError, "orca"):
            engines.load(self.root)


class VersionTests(unittest.TestCase):
    def test_a_beta_comes_before_its_release(self):
        tags = ["2.9.8", "3.0.0-alpha15", "3.0.0-beta1", "3.0.0-beta2", "3.0.0-beta10", "3.0.0-rc1", "3.0.0", "3.0.1-beta1", "3.0.1"]
        self.assertEqual(sorted(reversed(tags), key=lambda t: engines.version(t, "")), tags)

    def test_numbers_are_compared_as_numbers(self):
        self.assertLess(engines.version("v2.5.9", "v"), engines.version("v2.5.10", "v"))
        self.assertEqual(engines.version("v2.5", "v"), engines.version("v2.5.0", "v"))

    def test_a_tag_that_is_no_version_is_none(self):
        for tag in ("nightly-builds", "version_3.0.0-beta1", "v2.5.4-hotfix"):
            self.assertIsNone(engines.version(tag, "v"), tag)


class PlanTests(RepositoryTest):
    def plan(self, build=""):
        return engines.plan(engines.load(self.root), build)

    def test_every_slice_of_the_engines_asked_for(self):
        plan = self.plan("orca=8 prusa")
        self.assertEqual([(s["id"], s["slice"], s["revision"]) for s in plan["slices"]],
                         [("orca", "ios", 8), ("orca", "ios-simulator", 8),
                          ("prusa", "ios", 0), ("prusa", "ios-simulator", 0), ("prusa", "macos", 0)])
        self.assertEqual([(e["id"], e["mac"]) for e in plan["engines"]], [("orca", False), ("prusa", True)])
        self.assertEqual(plan["slices"], self.plan("orca=8 prusa=0")["slices"])

    def test_an_engines_job_leaves_out_the_tests_of_published_ones(self):
        """One that isn't published has no tests in the package, and Xcode doesn't take a name that isn't there."""
        self.assertEqual([e["others"] for e in self.plan("all")["engines"]], ["", "SlicerKitOrcaTests"])

    def test_nothing_to_build_unless_asked(self):
        self.assertEqual((self.plan()["slices"], self.plan()["engines"]), ([], []))
        self.assertEqual(len(self.plan("all")["engines"]), 2)

    def test_an_unknown_engine_or_revision_is_an_error(self):
        for build in ("cura", "orca=new", "orca orca"):
            with self.assertRaises(engines.EngineError):
                self.plan(build)

    def test_golden_tests_run_on_published_engines(self):
        plan = self.plan()
        self.assertEqual([e["id"] for e in plan["golden"]], ["orca"])
        self.assertEqual([e["id"] for e in plan["desktop"]], ["orca"])

    def test_recorded_results_are_for_the_binary_that_this_source_builds(self):
        self.locks["prusa"]["binary"] = dict(self.locks["orca"]["binary"], inputs_hash=engines.inputs_hash(self.engine("prusa")))
        self.write_lock("prusa")
        self.assertEqual([e["id"] for e in self.plan()["golden"]], ["orca", "prusa"])
        self.assertEqual([e["id"] for e in self.plan()["desktop"]], ["orca"])
        self.write("engines/prusa/shim/engine.cpp", "changed\n")
        self.assertEqual([e["id"] for e in self.plan()["golden"]], ["orca"])

    def test_an_engine_that_a_run_builds_is_tested_by_its_own_build_alone(self):
        """Its published binary would meet results that were recorded for the new one, and stop the release."""
        plan = self.plan("orca=8")
        self.assertEqual((plan["golden"], plan["desktop"]), ([], []))
        self.assertEqual([e["id"] for e in plan["engines"]], ["orca"])
        self.assertEqual([e["id"] for e in self.plan("prusa")["desktop"]], ["orca"])

    def test_a_third_engine_needs_only_an_entry(self):
        third = dict(PRUSA, id="cura", product="SlicerKitCura")
        self.entries(ORCA, PRUSA, third)
        self.locks["cura"] = json.loads(json.dumps(self.locks["prusa"]).replace("Prusa", "Cura"))
        self.write_lock("cura")
        plan = self.plan("all")
        self.assertEqual([(e["id"], e["binary"]) for e in plan["engines"]][2], ("cura", "CuraEngineCore"))
        self.assertEqual(engines.release_plan(engines.load(self.root), "")["build"], "prusa=1 cura=1")

    def test_an_unfinished_engine_is_built_when_asked_and_never_released(self):
        self.entries(ORCA, dict(PRUSA, in_releases=False))
        self.assertEqual([e["id"] for e in self.plan("prusa")["engines"]], ["prusa"])
        found = engines.load(self.root)
        for rebuild, build in (("", ""), ("all", "orca=8")):
            released = engines.release_plan(found, rebuild)
            self.assertEqual((released["build"], [step["id"] for step in released["plan"]]), (build, ["orca"]))
        self.assertEqual([e.id for e, _ in engines.steps_of(found, engines.release_plan(found, "")["plan"])], ["orca"])
        engines.check_published(found)
        with self.assertRaisesRegex(engines.EngineError, "prusa.*in_releases"):
            engines.release_plan(found, "prusa")

    def test_the_cores_run_leaves_out_engines_that_run_on_the_mac(self):
        """Their own jobs test them there, with the binary that belongs to this source."""
        self.assertEqual(engines.skip_mac_tests(engines.load(self.root)), "--skip SlicerKitPrusaTests")


class InputsHashTests(RepositoryTest):
    def test_the_way_a_hash_is_made_stays(self):
        """Another number here means that every engine's binary is rebuilt by the next release. It's what the shell
        script that recorded 0.7.0's hash gives for these files."""
        self.assertEqual(engines.inputs_hash(self.engine("orca")), "37e7386afdcb91f49a4ba8efa584c51d058a0ee3216d0b5c502beb68c6108469")

    def test_orcas_hash_is_over_the_files_that_its_binary_is_built_from(self):
        orca = next(e for e in engines.load(ROOT) if e.id == "orca")
        names = [name.split("  ")[1] for name in engines.input_sums(orca)]
        self.assertIn("abi/sk_engine.h", names)
        self.assertIn("engines/orca/scripts/build-engine.sh", names)
        self.assertNotIn("engines/orca/scripts/ci", " ".join(names))
        self.assertEqual(names, sorted(names))

    def test_it_changes_with_the_shim_the_abi_and_the_core(self):
        before = {e: engines.inputs_hash(self.engine(e)) for e in ("orca", "prusa")}
        self.write("engines/prusa/shim/engine.cpp", "changed\n")
        self.assertEqual(engines.inputs_hash(self.engine("orca")), before["orca"])
        self.assertNotEqual(engines.inputs_hash(self.engine("prusa")), before["prusa"])
        self.write("abi/sk_engine.h", "// changed\n")
        self.assertNotEqual(engines.inputs_hash(self.engine("orca")), before["orca"])

    def test_the_binary_and_the_note_dont_count(self):
        before = engines.inputs_hash(self.engine("prusa"))
        self.locks["prusa"]["binary"]["revision"] = 4
        self.locks["prusa"]["upstream"]["note"] = "Another note."
        self.write_lock("prusa")
        self.assertEqual(engines.inputs_hash(self.engine("prusa")), before)
        self.locks["prusa"]["fork"]["commit"] = "3" * 40
        self.write_lock("prusa")
        self.assertNotEqual(engines.inputs_hash(self.engine("prusa")), before)


class ReleaseTests(RepositoryTest):
    repository = "h3ckman/SlicerKit"

    def setUp(self):
        super().setUp()
        self.assets = self.root / "assets"
        self.assets.mkdir()

    def plan(self, force=""):
        return engines.release_plan(engines.load(self.root), force)

    def built(self, binary, data):
        (self.assets / f"{binary}.xcframework.zip").write_bytes(data)
        (self.assets / f"{binary}.xcframework.zip.sha256").write_text(sha256(data) + "\n", encoding="utf-8")

    def release(self, force=""):
        """A release up to its commit: Prusa's engine built, Orca's reused."""
        plan = self.plan(force)["plan"]
        self.built("PrusaEngineCore", b"Prusa's engine, revision 1")
        engines.collect(engines.load(self.root), plan, self.assets)
        engines.point_locks(engines.load(self.root), plan, self.assets, "0.8.0", self.repository)
        return plan

    def test_only_an_engine_whose_inputs_changed_is_built(self):
        self.assertEqual(self.plan(), {"build": "prusa=1", "plan": [
            {"id": "orca", "rebuild": False, "revision": 7}, {"id": "prusa", "rebuild": True, "revision": 1}]})

    def test_a_person_can_ask_for_a_rebuild(self):
        self.assertEqual(self.plan("orca")["build"], "orca=8 prusa=1")
        with self.assertRaisesRegex(engines.EngineError, "cura"):
            self.plan("cura")

    def test_every_lock_names_its_archive_on_this_release(self):
        orca = self.read_lock("orca")["binary"]
        self.release()
        address = "https://github.com/h3ckman/SlicerKit/releases/download/0.8.0"
        self.assertEqual(self.read_lock("orca")["binary"], dict(
            orca, release="0.8.0", url=f"{address}/OrcaEngineCore.xcframework.zip"))
        self.assertEqual(self.read_lock("prusa")["binary"], {
            "revision": 1, "release": "0.8.0", "url": f"{address}/PrusaEngineCore.xcframework.zip",
            "checksum": sha256(b"Prusa's engine, revision 1"), "inputs_hash": engines.inputs_hash(self.engine("prusa"))})
        engines.check_assets(engines.load(self.root), self.assets, "0.8.0", self.repository)

    def test_it_stops_when_the_published_archive_isnt_the_locks(self):
        self.locks["orca"]["binary"]["checksum"] = "0" * 64
        self.write_lock("orca")
        with self.assertRaisesRegex(engines.EngineError, "OrcaEngineCore.*0000"):
            self.release()

    def test_it_stops_when_a_built_archive_isnt_its_checksums(self):
        self.built("PrusaEngineCore", b"one build")
        (self.assets / "PrusaEngineCore.xcframework.zip").write_bytes(b"another")
        with self.assertRaisesRegex(engines.EngineError, "PrusaEngineCore"):
            engines.collect(engines.load(self.root), self.plan()["plan"], self.assets)

    def test_it_stops_when_a_built_archive_is_missing(self):
        with self.assertRaisesRegex(engines.EngineError, "PrusaEngineCore"):
            engines.collect(engines.load(self.root), self.plan()["plan"], self.assets)

    def test_it_stops_when_any_uploaded_archive_isnt_the_locks(self):
        self.release()
        for binary in ("OrcaEngineCore", "PrusaEngineCore"):
            archive = self.assets / f"{binary}.xcframework.zip"
            good = archive.read_bytes()
            archive.write_bytes(good + b" damaged")
            with self.assertRaisesRegex(engines.EngineError, binary):
                engines.check_assets(engines.load(self.root), self.assets, "0.8.0", self.repository)
            archive.write_bytes(good)

    def test_it_stops_when_a_lock_names_another_release(self):
        self.release()
        with self.assertRaisesRegex(engines.EngineError, "0.9.0"):
            engines.check_assets(engines.load(self.root), self.assets, "0.9.0", self.repository)

    def test_the_commit_says_what_each_engine_is(self):
        self.assertEqual(engines.describe(engines.load(self.root), self.plan()["plan"]),
                         "the OrcaSlicer engine binary of revision 7 (v2.5.4), "
                         "a new PrusaSlicer engine binary (revision 1, version_3.0.0-beta1)")

    def test_a_release_where_nothing_changed_builds_nothing_and_keeps_every_binary(self):
        prusa = b"Prusa's engine, revision 1"
        archive = self.root.parent / "0.7.0/PrusaEngineCore.xcframework.zip"
        archive.write_bytes(prusa)
        self.locks["prusa"]["binary"] = {"revision": 1, "release": "0.7.0", "url": archive.as_uri(), "checksum": sha256(prusa),
                                         "inputs_hash": engines.inputs_hash(self.engine("prusa"))}
        self.write_lock("prusa")
        plan = self.plan()
        self.assertEqual((plan["build"], [step["rebuild"] for step in plan["plan"]]), ("", [False, False]))
        self.assertEqual(engines.plan(engines.load(self.root), plan["build"])["slices"], [])
        engines.collect(engines.load(self.root), plan["plan"], self.assets)
        engines.point_locks(engines.load(self.root), plan["plan"], self.assets, "0.8.0", self.repository)
        engines.check_assets(engines.load(self.root), self.assets, "0.8.0", self.repository)
        self.assertEqual((self.assets / archive.name).read_bytes(), prusa)
        self.assertEqual({e: self.read_lock(e)["binary"]["revision"] for e in ("orca", "prusa")}, {"orca": 7, "prusa": 1})

    def test_a_network_error_while_an_archive_downloads_says_which_one(self):
        address = self.read_lock("orca")["binary"]["url"]
        for error in (http.client.IncompleteRead(b"half"), ConnectionResetError("reset"), TimeoutError("slow")):
            response = unittest.mock.MagicMock()
            response.__enter__.return_value.read.side_effect = error
            with unittest.mock.patch("urllib.request.urlopen", return_value=response):
                with self.assertRaisesRegex(engines.EngineError, address):
                    engines.collect(engines.load(self.root), self.plan()["plan"], self.assets)
        self.assertEqual(list(self.assets.iterdir()), [])

    def test_an_engine_that_was_never_published_cant_be_checked(self):
        with self.assertRaisesRegex(engines.EngineError, "prusa.*published"):
            engines.check_published([self.engine("prusa")])

    def test_a_published_engine_can_be_fetched_and_checked(self):
        engines.check_published([self.engine("orca")])
        self.locks["orca"]["binary"]["checksum"] = "0" * 64
        self.write_lock("orca")
        with self.assertRaisesRegex(engines.EngineError, "OrcaEngineCore"):
            engines.check_published([self.engine("orca")])


class OutputTests(RepositoryTest):
    """What the workflows read, from the script itself."""

    def setUp(self):
        super().setUp()
        self.script = self.root / "scripts/ci/engines.py"
        self.script.parent.mkdir(parents=True)
        shutil.copy(ROOT / "scripts/ci/engines.py", self.script)

    def script_run(self, *arguments):
        return subprocess.run([sys.executable, str(self.script), *arguments], capture_output=True, text=True)

    def outputs(self, *arguments):
        done = self.script_run(*arguments)
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        return dict(line.split("=", 1) for line in done.stdout.splitlines())

    def test_plan_prints_each_matrix_as_json_on_a_line(self):
        found = self.outputs("plan", "--build", "prusa=3")
        self.assertEqual({name: json.loads(value) for name, value in found.items()},
                         json.loads(json.dumps(engines.plan(engines.load(self.root), "prusa=3"))))
        self.assertEqual(self.outputs("plan")["slices"], "[]")

    def test_the_other_commands_take_the_plan_that_release_plan_prints(self):
        found = self.outputs("release-plan", "--rebuild", "")
        self.assertEqual((sorted(found), found["build"]), (["build", "plan"], "prusa=1"))
        self.assertIn("a new PrusaSlicer engine binary (revision 1", self.script_run("describe", found["plan"]).stdout)

    def test_the_workflows_read_outputs_that_the_scripts_print(self):
        for workflow, step, command in (("apple.yml", "plan", "plan"), ("release.yml", "engines", "release-plan")):
            text = (ROOT / ".github/workflows" / workflow).read_text(encoding="utf-8")
            read = set(re.findall(rf"steps\.{step}\.outputs\.([\w-]+)", text))
            self.assertEqual(read, set(self.outputs(command)), workflow)

    def test_an_error_is_githubs_annotation_and_fails_the_step(self):
        done = self.script_run("release-plan", "--rebuild", "cura")
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertTrue(done.stderr.startswith("::error::cura isn't an engine"), done.stderr)


class SiteTests(RepositoryTest):
    page = "<ul>\n    <!-- engines -->\n</ul>\n"

    def test_the_site_links_each_published_engine(self):
        found = engines.load(self.root)
        self.assertEqual([e.product for e in engines.published(found)], ["SlicerKitOrca"])
        page = engines.site_index(self.page, found)
        self.assertIn('<a href="slicerkitorca/documentation/slicerkitorca/">SlicerKitOrca</a>', page)
        self.assertNotIn("SlicerKitPrusa", page)
        self.locks["prusa"]["binary"] = self.locks["orca"]["binary"]
        self.write_lock("prusa")
        self.assertIn("PrusaSlicer's engine", engines.site_index(self.page, engines.load(self.root)))

    def test_a_page_without_the_marker_is_an_error(self):
        with self.assertRaisesRegex(engines.EngineError, "engines -->"):
            engines.site_index("<ul></ul>", engines.load(self.root))

    def test_this_repositorys_page_has_the_marker(self):
        page = (ROOT / ".github/pages/index.html").read_text(encoding="utf-8")
        self.assertIn("SlicerKitOrca", engines.site_index(page, engines.load(ROOT)))


class MacPythonTests(unittest.TestCase):
    """apple.yml's core runs engines.py on Alex's Mac with the Python that macOS has, 3.9."""
    script = ROOT / "scripts/ci/engines.py"

    def test_engines_py_is_python_3_9(self):
        ast.parse(self.script.read_text(encoding="utf-8"), str(self.script), feature_version=(3, 9))

    # The parser of a newer Python lets some newer syntax pass, and knows nothing of newer functions.
    @unittest.skipUnless(sys.platform == "darwin", "needs macOS's own Python")
    def test_cores_command_runs_with_macos_python(self):
        done = subprocess.run(["/usr/bin/python3", str(self.script), "skip-mac-tests"], capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stdout), (0, engines.skip_mac_tests(engines.load(ROOT)) + "\n"), done.stderr)


if __name__ == "__main__":
    unittest.main()
