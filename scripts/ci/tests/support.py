# SPDX-License-Identifier: MPL-2.0
"""A repository made for a test: a list of engines, their lock files, and no network."""
import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "scripts/ci"))

ORCA = {"id": "orca", "product": "SlicerKitOrca", "slices": ["ios", "ios-simulator"], "build_tools": ["ninja", "texinfo"],
        "golden_results": "Tests/Golden/baselines.json", "golden_desktop": True, "merge_new_cores": True, "in_releases": True}
PRUSA = {"id": "prusa", "product": "SlicerKitPrusa", "slices": ["ios", "ios-simulator", "macos"], "build_tools": ["ninja"],
         "golden_results": "Tests/Golden/cases.json", "golden_desktop": False, "merge_new_cores": False, "in_releases": True}


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def lock(name, binary, upstream, prefix, version, core, fork):
    archive = f"https://github.com/{fork}/releases/download/{core}/{fork.split('/')[1]}-{version}"
    return {
        "schema": 2,
        "engine": {"id": name.lower(), "display_name": name, "binary": binary, "entry_symbol": "sk_engine"},
        "upstream": {"repo": upstream, "tag_prefix": prefix, "tag": prefix + version, "commit": "1" * 40, "note": "A note."},
        "fork": {"repo": fork, "branch": f"core/{prefix}{version}", "commit": "2" * 40, "core": {
            "release": core,
            "ios": {"url": f"{archive}-ios-device.tar.xz", "sha256": "a" * 64},
            "ios-simulator": {"url": f"{archive}-ios-simulator.tar.xz", "sha256": "b" * 64},
            "macos": {"url": f"{archive}-macos-arm64.tar.xz", "sha256": "c" * 64}}},
        "toolchain": {"deployment_target": {"ios": "17.0", "macos": "14.0"}},
        "binary": {"revision": 0, "release": None, "url": None, "checksum": None, "inputs_hash": None},
    }


class RepositoryTest(unittest.TestCase):
    """`self.root` is a git repository with two engines: Orca's is published, Prusa's isn't yet."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name).resolve() / "repository"
        self.write("abi/sk_engine.h", "// the ABI\n")
        self.entries(ORCA, PRUSA)
        for engine in ("orca", "prusa"):
            for name in ("shim/engine.cpp", "scripts/build-engine.sh", "scripts/package-xcframework.sh"):
                self.write(f"engines/{engine}/{name}", f"{engine} {name}\n")
        self.locks = {
            "orca": lock("OrcaSlicer", "OrcaEngineCore", "OrcaSlicer/OrcaSlicer", "v", "2.5.4", "core-v2.5.4-r1", "h3ckman/OrcaCore"),
            "prusa": lock("PrusaSlicer", "PrusaEngineCore", "prusa3d/PrusaSlicer", "version_", "3.0.0-beta1",
                          "core-v3.0.0-beta1-r1", "h3ckman/PrusaCore")}
        for engine in self.locks:
            self.write_lock(engine)
        for arguments in (["init", "-q"], ["add", "."]):
            subprocess.run(["git", "-C", str(self.root), *arguments], check=True)
        import engines
        # What a release published: an archive beside the repository, found by a file: address.
        self.published = b"Orca's engine, revision 7"
        archive = self.root.parent / "0.7.0/OrcaEngineCore.xcframework.zip"
        archive.parent.mkdir()
        archive.write_bytes(self.published)
        self.locks["orca"]["binary"] = {"revision": 7, "release": "0.7.0", "url": archive.as_uri(),
                                        "checksum": sha256(self.published),
                                        "inputs_hash": engines.inputs_hash(self.engine("orca"))}
        self.write_lock("orca")

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def write_lock(self, engine):
        self.write(f"engines/{engine}/engine.lock.json", json.dumps(self.locks[engine], indent=2) + "\n")

    def read_lock(self, engine):
        return json.loads((self.root / f"engines/{engine}/engine.lock.json").read_text(encoding="utf-8"))

    def entries(self, *entries):
        self.write("engines/engines.json", json.dumps({"schema": 1, "engines": entries}))

    def engine(self, identifier):
        import engines
        return next(e for e in engines.load(self.root) if e.id == identifier)
