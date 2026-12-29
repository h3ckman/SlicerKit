#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""What the workflows need to know about each slicer engine: engines/engines.json and the engines' lock files.

    scripts/ci/engines.py plan [--build "orca=8 prusa" | --build all]     the matrices of apple.yml
    scripts/ci/engines.py inputs-hash <engine>                            what its binary is built from
    scripts/ci/engines.py set-revision <engine> <number>                  before a build
    scripts/ci/engines.py skip-mac-tests                                  swift test's arguments for the core alone
    scripts/ci/engines.py products                                        published engines' Swift products
    scripts/ci/engines.py site-index <page>                               the site's first page, with them
  For release.yml, with the plan that release-plan prints:
    scripts/ci/engines.py release-plan [--rebuild "orca" | --rebuild all]
    scripts/ci/engines.py collect <plan> <folder>                         every archive, built or published, checked
    scripts/ci/engines.py point-locks <plan> <folder> <version> <owner/repository>
    scripts/ci/engines.py describe <plan>
    scripts/ci/engines.py check-assets <folder> <version> <owner/repository>
    scripts/ci/engines.py check-published

plan and release-plan print key=value lines for $GITHUB_OUTPUT. Everything else that fails says what it
expected and exits 1. Standard library only, and Python 3.9, which macOS has; tests:
python3 -m unittest discover -s scripts/ci/tests
"""
import argparse
import hashlib
import html
import http.client
import json
import pathlib
import re
import subprocess
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
SLICES = ("ios", "ios-simulator", "macos")
FIELDS = {"id": str, "product": str, "slices": list, "build_tools": list, "golden_results": str,
          "golden_desktop": bool, "merge_new_cores": bool, "in_releases": bool}
SITE_MARKER = "<!-- engines -->"


class EngineError(Exception):
    """Something isn't as the list, a lock file or a release says."""


class Engine:
    """One entry of engines/engines.json, with its lock file."""

    def __init__(self, root, entry):
        wrong = [f"{name} is missing" for name in FIELDS if name not in entry]
        wrong += [f"{name} isn't a field" for name in entry if name not in FIELDS]
        wrong += [f"{name} should be a {kind.__name__}" for name, kind in FIELDS.items()
                  if name in entry and not isinstance(entry[name], kind)]
        if not wrong:
            wrong = [f"{name} isn't one of the slices {', '.join(SLICES)}" for name in entry["slices"] if name not in SLICES]
            wrong += [] if entry["slices"] else ["slices is empty"]
        if wrong:
            raise EngineError(f"engines/engines.json, {entry.get('id', 'an engine')}: {'; '.join(wrong)}")
        self.root = root
        self.id = entry["id"]
        self.product = entry["product"]
        self.slices = entry["slices"]
        self.build_tools = entry["build_tools"]
        self.golden_results = entry["golden_results"]
        self.golden_desktop = entry["golden_desktop"]
        self.merge_new_cores = entry["merge_new_cores"]
        self.in_releases = entry["in_releases"]
        self.folder = root / "engines" / self.id
        self.lock_path = self.folder / "engine.lock.json"
        self.lock = json.loads(self.lock_path.read_text(encoding="utf-8"))
        self.name = self.lock["engine"]["display_name"]
        self.binary = self.lock["engine"]["binary"]

    @property
    def archive(self):
        return f"{self.binary}.xcframework.zip"

    @property
    def is_published(self):
        return bool(self.lock["binary"]["url"] and self.lock["binary"]["checksum"])

    @property
    def revision(self):
        return self.lock["binary"]["revision"] or 0

    @property
    def has_changed(self):
        """Whether the published binary was built from something else than this source."""
        return self.lock["binary"]["inputs_hash"] != inputs_hash(self)

    def save(self):
        self.lock_path.write_text(json.dumps(self.lock, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def load(root=ROOT):
    document = json.loads((root / "engines/engines.json").read_text(encoding="utf-8"))
    if document.get("schema") != 1:
        raise EngineError(f"engines/engines.json has schema {document.get('schema')}; this script reads 1")
    found = [Engine(root, entry) for entry in document["engines"]]
    for engine in found:
        if sum(other.id == engine.id for other in found) > 1:
            raise EngineError(f"engines/engines.json names {engine.id} more than once")
    return found


# Versions

STAGES = {"alpha": 0, "beta": 1, "rc": 2, None: 3}
RELEASE = STAGES[None]


def version(tag, prefix):
    """A tag as something to sort by, or None for one that isn't a version: 3.0.0-beta1 < -beta2 < -rc1 < 3.0.0."""
    if not tag.startswith(prefix):
        return None
    match = re.fullmatch(r"(\d+)\.(\d+)(?:\.(\d+))?(?:-(alpha|beta|rc)\.?(\d*))?", tag[len(prefix):])
    if not match:
        return None
    major, minor, patch, stage, number = match.groups()
    return (int(major), int(minor), int(patch or 0), STAGES[stage], int(number or 0))


def locked_version(engine):
    """The version of the slicer that an engine is built from."""
    tag, prefix = engine.lock["upstream"]["tag"], engine.lock["upstream"]["tag_prefix"]
    found = version(tag, prefix)
    if found is None:
        raise EngineError(f"engines/{engine.id}/engine.lock.json: the tag {tag} should be {prefix}<version>, "
                          "with -alpha<n>, -beta<n>, -rc<n> or nothing after it")
    return found


# What an engine's binary is built from

def input_sums(engine):
    """A line for each file that git tracks among the engine's inputs: its SHA-256 and its path."""
    folder = f"engines/{engine.id}"
    listed = subprocess.run(["git", "-C", str(engine.root), "ls-files", "-z", "abi", f"{folder}/shim",
                             f"{folder}/scripts/build-engine.sh", f"{folder}/scripts/package-xcframework.sh"],
                            check=True, capture_output=True).stdout
    return [f"{hashlib.sha256((engine.root / name.decode()).read_bytes()).hexdigest()}  {name.decode()}"
            for name in sorted(listed.split(b"\0")[:-1])]


def inputs_hash(engine):
    """A SHA-256 over the lock file without its binary and note (so the slicer, the core and the oldest systems), the
    ABI, the shim and the build scripts. The lock file records the published binary's; a change means a new binary."""
    lock = {key: value for key, value in engine.lock.items() if key != "binary"}
    lock["upstream"] = {key: value for key, value in lock["upstream"].items() if key != "note"}
    text = json.dumps(lock, indent=2, sort_keys=True, ensure_ascii=False) + "\n"
    return hashlib.sha256((text + "".join(line + "\n" for line in input_sums(engine))).encode()).hexdigest()


# What a run of apple.yml builds and tests

def chosen(engines, text):
    """The engines that a list like "orca=8 prusa" or "all" names, each with the revision it gives, or None."""
    if text.strip() == "all":
        return {engine.id: None for engine in engines}
    found = {}
    for word in text.split():
        name, _, revision = word.partition("=")
        if name not in [engine.id for engine in engines]:
            raise EngineError(f"{name} isn't an engine; engines/engines.json has {', '.join(e.id for e in engines)}")
        if name in found:
            raise EngineError(f"{name} is named twice in '{text}'")
        if "=" in word and not revision.isdigit():
            raise EngineError(f"'{word}' should be <engine>=<revision>, a number")
        found[name] = int(revision) if revision else None
    return found


def job(engine, revision=None):
    """What a job of a matrix knows about its engine."""
    return {"id": engine.id, "name": engine.name, "product": engine.product, "binary": engine.binary,
            "revision": engine.revision if revision is None else revision, "tools": " ".join(engine.build_tools),
            "results": engine.golden_results, "mac": "macos" in engine.slices, "desktop": engine.golden_desktop}


def plan(engines, build):
    building = chosen(engines, build)
    # Results that only the engine recorded belong to the binary that this source builds. Until a release publishes
    # that one, the engine's own build tests it. The desktop app's are compared with whatever is published, except in a
    # run that builds the engine: there the old binary could meet results recorded for the new one, and stop a release.
    golden = [e for e in engines if e.is_published and e.id not in building and (e.golden_desktop or not e.has_changed)]
    def others(engine):
        """The test targets of the engines that Package.swift has beside this one, where only this one was built."""
        return " ".join(f"{e.product}Tests" for e in engines if e.is_published and e.id != engine.id)

    return {
        "engines": [dict(job(e, building[e.id]), others=others(e)) for e in engines if e.id in building],
        "slices": [dict(job(e, building[e.id]), slice=s) for e in engines if e.id in building for s in e.slices],
        "golden": [job(e) for e in golden],
        "desktop": [job(e) for e in golden if e.golden_desktop],
    }


def skip_mac_tests(engines):
    return " ".join(f"--skip {engine.product}Tests" for engine in engines if "macos" in engine.slices)


# A release

def released(engines):
    """The engines that releases carry; the others aren't finished."""
    return [engine for engine in engines if engine.in_releases]


def release_plan(engines, rebuild):
    """Which engines a release builds, each with its next revision, and which it takes from the last one."""
    asked = chosen(released(engines) if rebuild.strip() == "all" else engines, rebuild)
    for engine in engines:
        if engine.id in asked and not engine.in_releases:
            raise EngineError(f"{engine.id} isn't in releases: engines/engines.json says in_releases false")
    steps = []
    for engine in released(engines):
        new = engine.id in asked or not engine.is_published or engine.has_changed
        steps.append({"id": engine.id, "rebuild": new, "revision": engine.revision + (1 if new else 0)})
    return {"build": " ".join(f"{s['id']}={s['revision']}" for s in steps if s["rebuild"]), "plan": steps}


def steps_of(engines, steps):
    """Each engine that releases carry with its step, and an error when the plan is for another list."""
    if [s["id"] for s in steps] != [e.id for e in released(engines)]:
        raise EngineError(f"the plan is for {[s['id'] for s in steps]}, the list has {[e.id for e in released(engines)]}")
    return list(zip(released(engines), steps))


def address(engine, release, repository):
    return f"https://github.com/{repository}/releases/download/{release}/{engine.archive}"


def fetch(url):
    try:
        with urllib.request.urlopen(url, timeout=300) as response:
            return response.read()
    except (OSError, http.client.HTTPException) as error:   # no answer, or one that stopped halfway
        raise EngineError(f"{url}: {error}") from error


def check(what, data, wanted):
    got = hashlib.sha256(data).hexdigest()
    if got != wanted:
        raise EngineError(f"{what} has the SHA-256 {got}, not {wanted}")


def read(folder, name):
    if not (folder / name).is_file():
        raise EngineError(f"{folder} should have {name}")
    return (folder / name).read_bytes()


def collect(engines, steps, folder):
    """Leaves every engine's archive in the folder, beside its .sha256: a new one is there already, one that's
    reused comes from the release that its lock file names."""
    for engine, step in steps_of(engines, steps):
        if step["rebuild"]:
            check(engine.archive, read(folder, engine.archive), read(folder, engine.archive + ".sha256").decode().strip())
        else:
            binary = engine.lock["binary"]
            data = fetch(binary["url"])
            check(binary["url"], data, binary["checksum"])
            (folder / engine.archive).write_bytes(data)
            (folder / f"{engine.archive}.sha256").write_text(binary["checksum"] + "\n", encoding="utf-8")


def point_locks(engines, steps, folder, release, repository):
    """Makes every lock file name its archive on this release."""
    for engine, step in steps_of(engines, steps):
        engine.lock["binary"] = {
            "revision": step["revision"], "release": release, "url": address(engine, release, repository),
            "checksum": hashlib.sha256(read(folder, engine.archive)).hexdigest(), "inputs_hash": inputs_hash(engine)}
        engine.save()


def check_assets(engines, folder, release, repository):
    """The archives that a draft release has, against the lock files that its commit has."""
    for engine in released(engines):
        binary = engine.lock["binary"]
        if binary["url"] != address(engine, release, repository):
            raise EngineError(f"engines/{engine.id}/engine.lock.json names {binary['url']}, "
                              f"not {address(engine, release, repository)}")
        check(engine.archive, read(folder, engine.archive), binary["checksum"])


def check_published(engines):
    for engine in released(engines):
        if not engine.is_published:
            raise EngineError(f"engines/{engine.id}/engine.lock.json names no published binary")
        check(engine.lock["binary"]["url"], fetch(engine.lock["binary"]["url"]), engine.lock["binary"]["checksum"])


def describe(engines, steps):
    return ", ".join(
        f"a new {e.name} engine binary (revision {s['revision']}, {e.lock['upstream']['tag']})" if s["rebuild"] else
        f"the {e.name} engine binary of revision {s['revision']} ({e.lock['upstream']['tag']})"
        for e, s in steps_of(engines, steps))


# The documentation site

def published(engines):
    """The engines that Package.swift has a product for on a machine that built none of them."""
    return [engine for engine in engines if engine.is_published]


def site_index(page, engines):
    if SITE_MARKER not in page:
        raise EngineError(f"the site's first page should have a line {SITE_MARKER}")
    items = [f'<li><a href="{e.product.lower()}/documentation/{e.product.lower()}/">{html.escape(e.product)}</a>\n'
             f"      <span>Slice models with {html.escape(e.name, quote=False)}'s engine, on the device (AGPL-3.0).</span></li>"
             for e in published(engines)]
    return page.replace(SITE_MARKER, "\n    ".join(items))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)

    def command(name, *arguments, **options):
        sub = commands.add_parser(name)
        for argument in arguments:
            sub.add_argument(argument)
        for option in options:
            sub.add_argument(f"--{option}", default="")

    command("plan", build="")
    command("inputs-hash", "engine")
    command("set-revision", "engine", "revision")
    command("skip-mac-tests")
    command("products")
    command("site-index", "page")
    command("release-plan", rebuild="")
    command("collect", "plan", "folder")
    command("point-locks", "plan", "folder", "release", "repository")
    command("describe", "plan")
    command("check-assets", "folder", "release", "repository")
    command("check-published")
    arguments = parser.parse_args()

    engines = load()
    steps = json.loads(arguments.plan) if "plan" in arguments else None
    folder = pathlib.Path(arguments.folder) if "folder" in arguments else None

    def one():
        name, = chosen(engines, arguments.engine)
        return next(engine for engine in engines if engine.id == name)

    if arguments.command == "plan":
        for name, value in plan(engines, arguments.build).items():
            print(f"{name}={json.dumps(value)}")
    elif arguments.command == "inputs-hash":
        print(inputs_hash(one()))
    elif arguments.command == "set-revision":
        engine = one()
        engine.lock["binary"]["revision"] = int(arguments.revision)
        engine.save()
    elif arguments.command == "skip-mac-tests":
        print(skip_mac_tests(engines))
    elif arguments.command == "products":
        print("\n".join(engine.product for engine in published(engines)))
    elif arguments.command == "site-index":
        print(site_index(pathlib.Path(arguments.page).read_text(encoding="utf-8"), engines), end="")
    elif arguments.command == "release-plan":
        decided = release_plan(engines, arguments.rebuild)
        print(f"build={decided['build']}")
        print(f"plan={json.dumps(decided['plan'])}")
    elif arguments.command == "collect":
        collect(engines, steps, folder)
    elif arguments.command == "point-locks":
        point_locks(engines, steps, folder, arguments.release, arguments.repository)
    elif arguments.command == "describe":
        print(describe(engines, steps))
    elif arguments.command == "check-assets":
        check_assets(engines, folder, arguments.release, arguments.repository)
    elif arguments.command == "check-published":
        check_published(engines)


if __name__ == "__main__":
    try:
        main()
    except EngineError as error:
        print(f"::error::{error}", file=sys.stderr)
        sys.exit(1)
