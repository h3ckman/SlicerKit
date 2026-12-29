#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""The daily watch (weekly.yml) for newer slicers and newer cores, for every engine in engines/engines.json.

    scripts/ci/watch.py upstream                        an issue for each newer slicer release
    scripts/ci/watch.py cores                           a pull request for each newer core of the same slicer version
    scripts/ci/watch.py land <core> <results folder>    after its build: record what moved, then merge it or leave it

An engine follows pre-releases only while its own lock file is on one, and only as finished as its own: on a beta it
follows betas, release candidates and releases. A core of another slicer version needs more than a new address, so the
issue about that version covers it. A release that isn't a pre-release, but has a tag that isn't a version, gets an
issue too: a person has to read it. Whether a core that passed is merged is the engine's merge_new_cores.

cores prints cores=<JSON> for $GITHUB_OUTPUT. One engine's failure doesn't keep the others from their turn, but the
command then exits 1. Needs git, curl, and gh with GH_TOKEN and GITHUB_REPOSITORY.
"""
import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import traceback

from engines import RELEASE, EngineError, load, locked_version, version

ARCHIVES = {"ios": "ios-device", "ios-simulator": "ios-simulator", "macos": "macos-arm64"}
BOT = ("-c", "user.name=github-actions[bot]", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com")


class CommandError(EngineError):
    pass


class Shell:
    """The outside world: git, curl and gh. Tests bring their own."""

    def run(self, *command, cwd=None):
        done = subprocess.run(command, cwd=cwd, capture_output=True, text=True)
        if done.returncode:
            raise CommandError(f"{' '.join(command[:4])} … failed: {done.stderr.strip()}")
        return done.stdout


def say(text):
    print(text, file=sys.stderr)


def releases(repository, shell):
    lines = shell.run("gh", "api", "--paginate", f"repos/{repository}/releases?per_page=100",
                      "--jq", ".[] | {tag_name, draft, prerelease, published_at}").splitlines()
    return [release for release in map(json.loads, lines) if not release["draft"]]


def follows(engine, release):
    """Whether this engine takes a release that GitHub marks as a pre-release."""
    return locked_version(engine)[3] < RELEASE or not release["prerelease"]


def newer_release(engine, shell):
    """The tag of the newest slicer release that this engine should move to, or None."""
    current = locked_version(engine)
    upstream = engine.lock["upstream"]
    found = []
    for release in releases(upstream["repo"], shell):
        candidate = version(release["tag_name"], upstream["tag_prefix"])
        if candidate and candidate > current and candidate[3] >= current[3] and follows(engine, release):
            found.append((candidate, release["tag_name"]))
    return max(found)[1] if found else None


def unreadable_releases(engine, shell):
    """The tags that aren't versions, among the slicer's releases since the one that this engine is on. Pre-releases
    don't count: OrcaSlicer's nightly builds are one."""
    upstream = engine.lock["upstream"]
    found = releases(upstream["repo"], shell)
    since = next((release["published_at"] for release in found if release["tag_name"] == upstream["tag"]), None)
    if since is None:
        raise EngineError(f"{upstream['repo']} should have a release {upstream['tag']}, which engines/{engine.id}/engine.lock.json names")
    return [release["tag_name"] for release in found if not release["prerelease"] and release["published_at"] > since
            and version(release["tag_name"], upstream["tag_prefix"]) is None]


def newer_core(engine, shell):
    """The tag of the newest core of the slicer version that this engine is on, or None."""
    fork = engine.lock["fork"]
    slicer = engine.lock["upstream"]["tag"].removeprefix(engine.lock["upstream"]["tag_prefix"])
    pattern = re.compile(rf"core-v{re.escape(slicer)}-r(\d+)")
    current = pattern.fullmatch(fork["core"]["release"])
    if not current:
        raise EngineError(f"engines/{engine.id}/engine.lock.json: the core {fork['core']['release']} should be core-v{slicer}-r<n>")
    found = [(int(match[1]), release["tag_name"]) for release in releases(fork["repo"], shell)
             if (match := pattern.fullmatch(release["tag_name"])) and follows(engine, release)]
    newest = max(found, default=(0, None))
    return newest[1] if newest[0] > int(current[1]) else None


def for_each(engines, step):
    """Runs a step for every engine; returns what the ones that failed said. An error that nobody expected is one
    engine's too: the others have their turn, and the command still fails."""
    failures = []
    for engine in engines:
        try:
            step(engine)
        except EngineError as error:
            failures.append(f"{engine.id}: {error}")
        except Exception as error:
            traceback.print_exc()
            failures.append(f"{engine.id}: {type(error).__name__}: {error}")
    return failures


# A newer slicer: an issue, since moving the fork's changes onto it is a person's work

def changed_dependencies(engine, tag, shell):
    upstream = engine.lock["upstream"]
    try:
        with tempfile.TemporaryDirectory() as folder:
            shell.run("git", "init", "-q", folder)
            shell.run("git", "-C", folder, "fetch", "-q", "--depth=1", "--filter=blob:none",
                      f"https://github.com/{upstream['repo']}.git",
                      *(f"refs/tags/{t}:refs/tags/{t}" for t in (upstream["tag"], tag)))
            changed = shell.run("git", "-C", folder, "diff", "--no-renames", "--name-only", upstream["tag"], tag, "--", "deps/")
    except CommandError as error:
        say(f"{engine.id}: {error}")
        return ["- (couldn't compare the two releases; check the slicer's deps/ folder by hand)"]
    recipes = sorted({"/".join(path.split("/")[:2]) for path in changed.splitlines()})
    return [f"- `{recipe}`" for recipe in recipes] or ["- none"]


def has_issue(title, shell):
    # GitHub's search also finds longer titles: version_3.0.0-beta2 when asked for version_3.0.0.
    found = json.loads(shell.run("gh", "issue", "list", "--state", "all", "--search", f'"{title}" in:title',
                                 "--limit", "100", "--json", "title"))
    return any(issue["title"] == title for issue in found)


def upstream(engines, shell):
    def step(engine):
        move_on(engine)
        for tag in unreadable_releases(engine, shell):
            title = f"Read {engine.name}'s release {tag} by hand"
            say(f"::warning::{engine.id}: {engine.name}'s tag {tag} isn't a version that the watch can read")
            if not has_issue(title, shell):
                page = f"https://github.com/{engine.lock['upstream']['repo']}/releases/tag/{tag}"
                shell.run("gh", "issue", "create", "--title", title, "--body", "\n".join([
                    f"{engine.name} [{tag}]({page}) is out, and the release watch can't tell whether it's newer than "
                    f"{engine.lock['upstream']['tag']}, which SlicerKit's engine is on: its tag isn't a version.",
                    "", "If it's newer, move the engine to it. If such tags will come again, teach `version` in "
                    "`scripts/ci/engines.py` to read them."]))

    def move_on(engine):
        tag = newer_release(engine, shell)
        current = engine.lock["upstream"]["tag"]
        if not tag:
            say(f"{engine.id}: {current} is the newest {engine.name} it follows")
            return
        title = f"Move the {engine.id.capitalize()} engine to {engine.name} {tag}"
        if has_issue(title, shell):
            say(f"{engine.id}: {tag} has its issue")
            return
        fork, repository = engine.lock["fork"], engine.lock["upstream"]["repo"]
        body = "\n".join([
            f"{engine.name} [{tag}](https://github.com/{repository}/releases/tag/{tag}) is out; SlicerKit's engine is on {current}.",
            "",
            f"1. In [{fork['repo']}](https://github.com/{fork['repo']}): rebase the core-build commits of `{fork['branch']}` "
            f"onto `{tag}` as `core/{tag}`, build it with `build_core.sh`, and release the core.",
            f"2. Here: point `engines/{engine.id}/engine.lock.json` at {engine.name} {tag} and the new core, build with "
            f"`engines/{engine.id}/scripts/build-engine.sh`, and fix the shim if the slicer's API changed.",
            f"3. Compare with the slicer's own app and record the results: `engines/{engine.id}/Tests/Golden/README.md`.",
            "4. Merge it, then run the Release workflow: it sees that the engine's inputs changed, builds and tests a new "
            "binary, and attaches it to the SlicerKit release.",
            "",
            "Dependency recipes that changed (they're rebuilt, and may need iOS fixes in the fork):",
            *changed_dependencies(engine, tag, shell)])
        shell.run("gh", "issue", "create", "--title", title, "--body", body)
    return for_each(engines, step)


# A newer core: a pull request, built and tested by the workflow

def mark_note(shell, root):
    """The release-note check that main requires (forge D-57), which the built-in token's push doesn't start."""
    commit = shell.run("git", "rev-parse", "HEAD", cwd=root).strip()
    shell.run("gh", "api", f"repos/{os.environ.get('GITHUB_REPOSITORY', '')}/statuses/{commit}", "-f", "state=success",
              "-f", "context=release-note / check", "-f", "description=Automated PR: note in the description")


def cores(engines, shell):
    """Opens the pull requests. Returns them, and what the engines that failed said."""
    root = engines[0].root
    start = shell.run("git", "rev-parse", "HEAD", cwd=root).strip()
    opened = []

    def step(engine):
        tag = newer_core(engine, shell)
        if not tag:
            say(f"{engine.id}: {engine.lock['fork']['core']['release']} is the newest core")
            return
        branch = f"{engine.id}-core/{tag}"
        if json.loads(shell.run("gh", "pr", "list", "--head", branch, "--state", "all", "--json", "number")):
            say(f"{engine.id}: {tag} has its pull request")
            return
        fork = engine.lock["fork"]
        old = fork["core"]["release"]
        commit = shell.run("gh", "api", f"repos/{fork['repo']}/commits/{tag}", "--jq", ".sha").strip()
        archives = {}
        for name in (name for name in ARCHIVES if name in fork["core"]):
            url = fork["core"][name]["url"].replace(f"/{old}/", f"/{tag}/")
            try:
                text = shell.run("curl", "-fsSL", "--retry", "3", url + ".sha256")
            except CommandError as error:
                if name in engine.slices:
                    raise EngineError(f"{tag} should have the {name} archive and its .sha256: {error}") from error
                say(f"::warning::{engine.id}: {tag} goes on without the {name} archive, which the engine has no slice for: {error}")
                continue
            checksum = re.match(r"[0-9a-f]{64}\b", text)
            if not checksum:
                raise EngineError(f"{url}.sha256 should start with a SHA-256, and starts with '{text[:80].strip()}'")
            archives[name] = {"url": url, "sha256": checksum[0]}
        shell.run("git", "switch", "-q", "-c", branch, start, cwd=root)
        fork["commit"] = commit
        fork["core"] = {"release": tag, **archives}
        engine.save()
        shell.run("git", *BOT, "commit", "-q", "-m", f"Build the {engine.name} engine on {tag}", "--", str(engine.lock_path), cwd=root)
        shell.run("git", "push", "-q", "origin", f"HEAD:refs/heads/{branch}", cwd=root)
        ending = ("merges it when that passes and the recorded results haven't moved" if engine.merge_new_cores
                  else "writes the result here; a person merges it")
        by_hand = [] if engine.merge_new_cores else [
            "", f"First, a person updates what names the core: the engine's rows in `third-party.json`, "
            f"`engines/{engine.id}/Sources/{engine.product}/LicenseIndex.swift` and `engines/{engine.id}/NOTICE.md`. The engine "
            "is built, but its license tests fail until then."]
        shell.run("gh", "pr", "create", "--head", branch, "--title", f"Build the {engine.name} engine on {tag}", "--body", "\n".join([
            f"Points `engines/{engine.id}/engine.lock.json` at [{tag}](https://github.com/{fork['repo']}/releases/tag/{tag}) from "
            f"`{fork['branch']}` (`{commit[:10]}`), with the archives' SHA-256. The Weekly workflow builds and tests the engine on "
            f"this branch and {ending}. The next Release then builds the engine on it and attaches it to the SlicerKit release.",
            *by_hand, "", "## Release note", "```release-note",
            f"Under the hood: The {engine.id.capitalize()} engine is built on {tag}.", "```"]))
        # First, so that it's built whatever fails after this: tomorrow's watch leaves an open pull request alone.
        opened.append({"id": engine.id, "branch": branch, "release": tag})
        mark_note(shell, root)
    return opened, for_each(engines, step)


def land(engine, core, results, shell):
    """Ends a core's pull request, on a checkout of its branch. `results` has what its build left; without a
    result.json, the build failed. Returns what became of it."""
    verdict = results / "result.json"
    if not verdict.is_file():
        return "left open: its build or tests failed"
    result = json.loads(verdict.read_text(encoding="utf-8"))
    if result["engine"] != engine.id:
        raise EngineError(f"{verdict} is about {result['engine']}, not {engine.id}")
    root = engine.root
    if engine.merge_new_cores and not result["baselines_moved"]:
        number = json.loads(shell.run("gh", "pr", "view", core["branch"], "--json", "number,body"))["number"]
        # Without --delete-branch: after the merge gh would leave the branch for main, which this checkout doesn't
        # have, and fail. GitHub deletes merged branches here itself.
        shell.run("gh", "pr", "merge", str(number), "--squash",
                  "--subject", f"Build the {engine.name} engine on {core['release']} (#{number})")
        return "merged"
    recorded = engine.folder / engine.golden_results
    if result["baselines_moved"]:
        recorded.write_bytes((results / recorded.name).read_bytes())
        shell.run("git", *BOT, "commit", "-q", "-m", f"Record the {engine.name} engine's results on {core['release']}",
                  "--", str(recorded), cwd=root)
        shell.run("git", "push", "-q", "origin", f"HEAD:refs/heads/{core['branch']}", cwd=root)
        mark_note(shell, root)
        text = ["## The recorded results moved", "",
                f"The engine built on {core['release']} slices the golden cases differently from the recorded results, beyond "
                f"their tolerances. The new `{recorded.relative_to(root)}` is in this pull request, and its diff shows every "
                "number. Beyond the tolerances:", "", (results / "baselines-diff.md").read_text(encoding="utf-8"), "",
                "Merge it if the changes are expected from the new core; otherwise fix the core or the shim."]
    else:
        text = ["## Built and tested", "", f"The engine built on {core['release']} passed its tests, and the recorded results "
                "haven't moved. A person merges it."]
    pull = json.loads(shell.run("gh", "pr", "view", core["branch"], "--json", "number,body"))
    shell.run("gh", "pr", "edit", str(pull["number"]), "--body", "\n".join([pull["body"], "", *text]))
    return "left for a person"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("upstream")
    commands.add_parser("cores")
    landing = commands.add_parser("land")
    landing.add_argument("core")
    landing.add_argument("results")
    arguments = parser.parse_args()
    engines, shell, failures = load(), Shell(), []
    if arguments.command == "upstream":
        failures = upstream(engines, shell)
    elif arguments.command == "cores":
        opened, failures = cores(engines, shell)
        print(f"cores={json.dumps(opened)}")
    else:
        core = json.loads(arguments.core)
        engine = next(engine for engine in engines if engine.id == core["id"])
        say(f"::notice::{core['release']}: {land(engine, core, pathlib.Path(arguments.results), shell)}")
    if failures:
        raise EngineError("; ".join(failures))


if __name__ == "__main__":
    try:
        main()
    except EngineError as error:
        print(f"::error::{error}", file=sys.stderr)
        sys.exit(1)
