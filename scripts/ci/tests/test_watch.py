# SPDX-License-Identifier: MPL-2.0
"""The daily watch for new slicers and cores, with GitHub played by a dictionary."""
import contextlib
import io
import json
import re
import unittest
from unittest import mock

from support import ROOT, RepositoryTest

import engines
import watch


def release(tag, prerelease=False, draft=False, day="2026-12-20"):
    return {"tag_name": tag, "prerelease": prerelease, "draft": draft, "published_at": f"{day}T12:00:00Z"}


class GitHub:
    """Answers the watch's commands and keeps them. Anything it doesn't know is an error."""

    def __init__(self):
        self.releases = {}          # repository: its releases
        self.issues = []            # titles
        self.pulls = []             # branches that have had a pull request
        self.sums = {}              # address: SHA-256
        self.commands = []
        self.broken = ""            # commands with this text fail

    def run(self, *command, cwd=None):
        self.commands.append(command)
        text = " ".join(command)
        if self.broken and self.broken in text:
            raise watch.CommandError(f"502: {text}")
        if command[:2] == ("gh", "api") and "/releases" in text:
            repository = next(part for part in command if "/releases" in part).split("/releases")[0].removeprefix("repos/")
            if repository not in self.releases:
                raise watch.CommandError(f"502: {repository}")
            return "\n".join(json.dumps(r) for r in self.releases[repository])
        if command[:2] == ("gh", "api") and "/commits/" in text:
            return "f" * 40
        if command[:2] == ("gh", "api") and "/statuses/" in text:
            return ""
        if command[:3] == ("gh", "issue", "list"):
            return json.dumps([{"title": title} for title in self.issues])
        if command[:3] == ("gh", "issue", "create"):
            self.issues.append(command[command.index("--title") + 1])
            return ""
        if command[:3] == ("gh", "pr", "list"):
            branch = command[command.index("--head") + 1]
            return json.dumps([{"number": 1}] if branch in self.pulls else [])
        if command[:3] == ("gh", "pr", "view"):
            return json.dumps({"number": 12, "body": "The first description."})
        if command[:2] == ("gh", "pr") and command[2] in ("create", "edit", "merge"):
            return ""
        if command[0] == "curl":
            address = command[-1]
            if address not in self.sums:
                raise watch.CommandError(f"404: {address}")
            return self.sums[address] + "\n"
        if command[0] == "git":
            if "diff" in command:
                return "deps/TBB/TBB.cmake\ndeps/TBB/fix.patch\ndeps/CMakeLists.txt\n"
            return "e" * 40 + "\n" if "rev-parse" in command else ""
        raise AssertionError(f"an unexpected command: {text}")

    def sent(self, *start):
        return [c for c in self.commands if c[:len(start)] == start]


class WatchTest(RepositoryTest):
    def setUp(self):
        super().setUp()
        self.github = GitHub()
        self.github.releases = {
            "OrcaSlicer/OrcaSlicer": [release("v2.5.4")], "h3ckman/OrcaCore": [release("core-v2.5.4-r1")],
            "prusa3d/PrusaSlicer": [release("version_3.0.0-beta1", True), release("version_2.9.8")],
            "h3ckman/PrusaCore": [release("core-v3.0.0-beta1-r1", True)]}

    def lock_on(self, engine, tag):
        self.locks[engine]["upstream"]["tag"] = tag
        self.write_lock(engine)


class NewReleaseTests(WatchTest):
    slicer = "prusa3d/PrusaSlicer"

    def newer(self, engine="prusa"):
        return watch.newer_release(self.engine(engine), self.github)

    def test_nothing_newer(self):
        self.assertIsNone(self.newer())
        self.assertIsNone(self.newer("orca"))

    def test_beta2_then_a_release_candidate_then_the_release(self):
        releases = self.github.releases[self.slicer]
        for tag, prerelease in (("version_3.0.0-beta2", True), ("version_3.0.0-rc1", True), ("version_3.0.0", False)):
            # GitHub's order is by date, so the newest version can be anywhere.
            releases.append(release(tag, prerelease))
            self.assertEqual(self.newer(), tag)
            self.lock_on("prusa", tag)
            self.assertIsNone(self.newer())

    def test_an_older_line_that_comes_out_later_isnt_newer(self):
        self.github.releases[self.slicer].insert(0, release("version_2.9.9"))
        self.assertIsNone(self.newer())

    def test_an_engine_on_a_beta_leaves_alphas_out(self):
        self.github.releases[self.slicer].insert(0, release("version_3.1.0-alpha1", True))
        self.assertIsNone(self.newer())

    def test_an_engine_on_a_release_leaves_betas_out(self):
        self.github.releases["OrcaSlicer/OrcaSlicer"] += [
            release("v2.6.0-beta", True), release("v2.6.0-rc1"), release("v2.6.0", True), release("nightly-builds", True)]
        self.assertIsNone(self.newer("orca"))
        self.github.releases["OrcaSlicer/OrcaSlicer"].append(release("v2.5.10"))
        self.assertEqual(self.newer("orca"), "v2.5.10")
        self.lock_on("prusa", "version_3.0.0")
        self.github.releases[self.slicer].append(release("version_3.0.1-beta1", True))
        self.assertIsNone(self.newer())

    def test_a_draft_doesnt_count(self):
        self.github.releases[self.slicer].append(release("version_3.0.0", draft=True))
        self.assertIsNone(self.newer())

    def test_a_lock_on_a_tag_that_is_no_version_is_an_error(self):
        self.lock_on("prusa", "3.0.0")
        with self.assertRaisesRegex(engines.EngineError, "version_"):
            self.newer()

    def test_it_opens_one_issue(self):
        self.github.releases[self.slicer].append(release("version_3.0.0-beta2", True))
        found = engines.load(self.root)
        self.assertEqual(watch.upstream(found, self.github), [])
        self.assertEqual(watch.upstream(found, self.github), [])
        self.assertEqual(self.github.issues, ["Move the Prusa engine to PrusaSlicer version_3.0.0-beta2"])
        body = self.github.sent("gh", "issue", "create")[0][-1]
        for text in ("https://github.com/prusa3d/PrusaSlicer/releases/tag/version_3.0.0-beta2", "h3ckman/PrusaCore",
                     "engines/prusa/engine.lock.json", "- `deps/TBB`", "- `deps/CMakeLists.txt`"):
            self.assertIn(text, body)

    def test_a_betas_issue_isnt_the_releases(self):
        self.github.issues = ["Move the Prusa engine to PrusaSlicer version_3.0.0-beta2"]
        self.github.releases[self.slicer].append(release("version_3.0.0"))
        watch.upstream(engines.load(self.root), self.github)
        self.assertEqual(self.github.issues[1:], ["Move the Prusa engine to PrusaSlicer version_3.0.0"])

    def test_a_stable_release_with_a_tag_it_cant_read_gets_an_issue(self):
        """Once, and beside the issue for the newest one that it can read."""
        self.github.releases["OrcaSlicer/OrcaSlicer"] += [
            release("v2.6", day="2026-12-26"), release("v2.6.1-hotfix", day="2026-12-27"),
            release("v2.4.0_old", day="2026-01-01"), release("nightly-builds", True, day="2026-12-27")]
        for _ in range(2):
            self.assertEqual(watch.upstream(engines.load(self.root), self.github), [])
        self.assertEqual(self.github.issues, ["Move the Orca engine to OrcaSlicer v2.6",
                                              "Read OrcaSlicer's release v2.6.1-hotfix by hand"])
        self.assertIn("https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.6.1-hotfix",
                      self.github.sent("gh", "issue", "create")[1][-1])

    def test_one_engines_failure_doesnt_hide_the_other(self):
        del self.github.releases["OrcaSlicer/OrcaSlicer"]
        self.github.releases[self.slicer].append(release("version_3.0.0"))
        failures = watch.upstream(engines.load(self.root), self.github)
        self.assertEqual(len(failures), 1)
        self.assertIn("orca", failures[0])
        self.assertEqual(len(self.github.issues), 1)

    def test_nor_does_an_error_that_nobody_expected(self):
        self.github.releases["OrcaSlicer/OrcaSlicer"] = [{"draft": False}]
        self.github.releases[self.slicer].append(release("version_3.0.0"))
        failures = watch.upstream(engines.load(self.root), self.github)
        self.assertEqual(len(failures), 1)
        self.assertIn("orca: KeyError", failures[0])
        self.assertEqual(len(self.github.issues), 1)


class NewCoreTests(WatchTest):
    def publish(self, repository, tag, name, version, prerelease=False, slices=("ios-device", "ios-simulator", "macos-arm64")):
        self.github.releases[repository].append(release(tag, prerelease))
        for number, archive in enumerate(slices):
            address = f"https://github.com/{repository}/releases/download/{tag}/{name}-{version}-{archive}.tar.xz.sha256"
            self.github.sums[address] = f"{str(number) * 64}  {name}"

    def test_a_newer_prusacore_is_seen_though_its_a_prerelease(self):
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta1-r2", "PrusaCore", "3.0.0-beta1", prerelease=True)
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta1-r10", "PrusaCore", "3.0.0-beta1", prerelease=True)
        opened, failures = watch.cores(engines.load(self.root), self.github)
        self.assertEqual(failures, [])
        self.assertEqual(opened, [{"id": "prusa", "branch": "prusa-core/core-v3.0.0-beta1-r10", "release": "core-v3.0.0-beta1-r10"}])
        lock = self.read_lock("prusa")
        self.assertEqual(lock["fork"]["commit"], "f" * 40)
        self.assertEqual(lock["fork"]["core"]["release"], "core-v3.0.0-beta1-r10")
        self.assertEqual(lock["fork"]["core"]["macos"], {
            "url": "https://github.com/h3ckman/PrusaCore/releases/download/core-v3.0.0-beta1-r10/PrusaCore-3.0.0-beta1-macos-arm64.tar.xz",
            "sha256": "2" * 64})
        self.assertEqual(lock["binary"], self.locks["prusa"]["binary"])
        body = self.github.sent("gh", "pr", "create")[0][-1]
        self.assertIn("```release-note\nUnder the hood: The Prusa engine is built on core-v3.0.0-beta1-r10.\n```", body)
        self.assertIn("a person merges it", body)
        for path in ("third-party.json", "engines/prusa/Sources/SlicerKitPrusa/LicenseIndex.swift", "engines/prusa/NOTICE.md"):
            self.assertIn(f"`{path}`", body)
        self.assertIn("its license tests fail until then", body)
        self.assertEqual(len(self.github.sent("git", "push")), 1)

    def test_orcas_cores_stay_on_releases(self):
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4", prerelease=True)
        self.assertEqual(watch.cores(engines.load(self.root), self.github), ([], []))
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r3", "OrcaCore", "2.5.4")
        opened, _ = watch.cores(engines.load(self.root), self.github)
        self.assertEqual(opened, [{"id": "orca", "branch": "orca-core/core-v2.5.4-r3", "release": "core-v2.5.4-r3"}])

    def test_a_core_of_another_version_waits_for_its_issue(self):
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta2-r1", "PrusaCore", "3.0.0-beta2", prerelease=True)
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-r1", "PrusaCore", "3.0.0")
        self.assertEqual(watch.cores(engines.load(self.root), self.github), ([], []))

    def test_a_core_that_has_a_pull_request_isnt_opened_again(self):
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4")
        self.github.pulls = ["orca-core/core-v2.5.4-r2"]
        self.assertEqual(watch.cores(engines.load(self.root), self.github), ([], []))

    def test_a_missing_archive_changes_nothing_and_the_other_engine_goes_on(self):
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4", slices=("ios-device",))
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta1-r2", "PrusaCore", "3.0.0-beta1", prerelease=True)
        opened, failures = watch.cores(engines.load(self.root), self.github)
        self.assertEqual([core["id"] for core in opened], ["prusa"])
        self.assertEqual(len(failures), 1)
        self.assertIn("ios-simulator", failures[0])
        self.assertEqual(self.read_lock("orca"), self.locks["orca"])

    def test_a_core_without_an_archive_that_its_engine_has_no_slice_for_is_taken(self):
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4", slices=("ios-device", "ios-simulator"))
        opened, failures = watch.cores(engines.load(self.root), self.github)
        self.assertEqual(([core["id"] for core in opened], failures), (["orca"], []))
        self.assertEqual(sorted(self.read_lock("orca")["fork"]["core"]), ["ios", "ios-simulator", "release"])

    def test_a_checksum_file_that_has_none_is_that_engines_error(self):
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4")
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta1-r2", "PrusaCore", "3.0.0-beta1", prerelease=True)
        for text in ("", "Not found"):
            self.github.sums = {k: text if "OrcaCore" in k else v for k, v in self.github.sums.items()}
            self.github.pulls = []
            opened, failures = watch.cores(engines.load(self.root), self.github)
            self.assertEqual([core["id"] for core in opened], ["prusa"])
            self.assertEqual(len(failures), 1)
            self.assertIn("ios-device.tar.xz.sha256", failures[0])
            self.write_lock("prusa")

    def test_an_open_pull_request_gets_its_build_though_its_status_failed(self):
        """The next day's watch sees the pull request and leaves it alone, so this run has to build it."""
        self.publish("h3ckman/OrcaCore", "core-v2.5.4-r2", "OrcaCore", "2.5.4")
        self.github.broken = "/statuses/"
        opened, failures = watch.cores(engines.load(self.root), self.github)
        self.assertEqual([core["id"] for core in opened], ["orca"])
        self.assertEqual(len(failures), 1)


    def test_the_workflow_gets_what_was_opened_though_another_engine_failed(self):
        self.publish("h3ckman/PrusaCore", "core-v3.0.0-beta1-r2", "PrusaCore", "3.0.0-beta1", prerelease=True)
        del self.github.releases["h3ckman/OrcaCore"]
        printed = io.StringIO()
        with (mock.patch("sys.argv", ["watch.py", "cores"]), mock.patch("watch.Shell", return_value=self.github),
              mock.patch("watch.load", return_value=engines.load(self.root)), contextlib.redirect_stdout(printed)):
            with self.assertRaisesRegex(engines.EngineError, "orca"):
                watch.main()
        name, value = printed.getvalue().rstrip("\n").split("=", 1)
        self.assertEqual((name, [core["id"] for core in json.loads(value)]), ("cores", ["prusa"]))


class LandTests(WatchTest):
    def setUp(self):
        super().setUp()
        self.results = self.root.parent / "results"
        self.results.mkdir()
        for engine, file in (("orca", "baselines.json"), ("prusa", "cases.json")):
            self.write(f"engines/{engine}/Tests/Golden/{file}", "recorded\n")

    def land(self, engine, moved=None):
        """What happens to the pull request; `moved` is None when the build failed."""
        if moved is not None:
            (self.results / "result.json").write_text(json.dumps({"engine": engine, "baselines_moved": moved}), encoding="utf-8")
        if moved:
            name = engines.pathlib.Path(self.engine(engine).golden_results).name
            (self.results / name).write_text("measured\n", encoding="utf-8")
            (self.results / "baselines-diff.md").write_text("| cube | 12.5 |\n", encoding="utf-8")
        core = {"id": engine, "branch": f"{engine}-core/r2", "release": "r2"}
        return watch.land(self.engine(engine), core, self.results, self.github)

    def test_orcas_merges_when_nothing_moved(self):
        self.assertEqual(self.land("orca", moved=False), "merged")
        merge, = self.github.sent("gh", "pr", "merge")
        self.assertIn("--squash", merge)
        # With it, gh leaves the merged branch for main in this checkout, which has no main, and fails after the merge.
        # GitHub deletes the branch itself (delete_branch_on_merge).
        self.assertNotIn("--delete-branch", merge)

    def test_prusas_never_merges(self):
        self.assertEqual(self.land("prusa", moved=False), "left for a person")
        self.assertEqual(self.land("prusa", moved=True), "left for a person")
        self.assertEqual(self.github.sent("gh", "pr", "merge"), [])
        self.assertIn("passed", self.github.sent("gh", "pr", "edit")[0][-1])

    def test_results_that_moved_are_recorded_and_left_for_a_person(self):
        self.assertEqual(self.land("orca", moved=True), "left for a person")
        self.assertEqual(self.github.sent("gh", "pr", "merge"), [])
        self.assertEqual((self.root / "engines/orca/Tests/Golden/baselines.json").read_text(encoding="utf-8"), "measured\n")
        body = self.github.sent("gh", "pr", "edit")[0][-1]
        self.assertIn("The first description.", body)
        self.assertIn("| cube | 12.5 |", body)
        self.assertEqual(len(self.github.sent("git", "push")), 1)

    def test_a_failed_build_is_left_open(self):
        for engine in ("orca", "prusa"):
            self.assertEqual(self.land(engine), "left open: its build or tests failed")
        self.assertEqual(self.github.commands, [])

    def test_the_result_is_the_last_thing_that_the_engines_job_leaves(self):
        """So it's there only when the whole job succeeded: a step without an if: runs when all before it did."""
        jobs = (ROOT / ".github/workflows/apple.yml").read_text(encoding="utf-8").split("\n  engine:\n")[1]
        steps = re.split(r"\n  \S", jobs)[0].split("\n      - ")[1:]
        writing = [number for number, step in enumerate(steps) if re.search(r"> \S*/result\.json", step)]
        self.assertEqual(writing, [len(steps) - 2])
        self.assertIn("name: engine-passed-", steps[-1])
        self.assertNotRegex("\n".join(steps[-2:]), r"(?m)^ +if:")
        weekly = (ROOT / ".github/workflows/weekly.yml").read_text(encoding="utf-8")
        self.assertIn("pattern: engine-*-${{ matrix.core.id }}", weekly)

    def test_another_engines_result_is_an_error(self):
        (self.results / "result.json").write_text('{"engine": "orca", "baselines_moved": false}', encoding="utf-8")
        with self.assertRaisesRegex(engines.EngineError, "orca"):
            self.land("prusa")


if __name__ == "__main__":
    unittest.main()
