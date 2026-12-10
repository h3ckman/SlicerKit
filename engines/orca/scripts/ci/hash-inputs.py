# SPDX-License-Identifier: AGPL-3.0-only
"""Print a SHA-256 over an engine's build inputs, for CI cache keys and engine.lock.json.

  python3 -I scripts/ci/hash-inputs.py deps     # what the dependency sysroots depend on
  python3 -I scripts/ci/hash-inputs.py engine   # everything the engine binary depends on

`deps` covers the pinned dependency and toolchain versions plus the dependency build
steps; `engine` adds the upstream release (repo, tag, commit), its patch series, the
build scripts, the ABI header, and the shim sources. File contents are hashed, not
timestamps. Notes and docs (`upstream.note`, `*.md`) and the CI helpers in scripts/ci/
don't change the binary, so they're left out: editing them never calls for a new
engine release.
"""
import hashlib
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]   # engines/orca
REPO = ROOT.parents[1]                               # repo root (abi/ is shared)
mode = sys.argv[1] if len(sys.argv) > 1 else "engine"
lock = json.loads((ROOT / "engine.lock.json").read_text())

DEP_STEPS = [
    "00_prerequisites.sh", "01_toolchain.sh", "05_zlib.sh", "06_libpng.sh", "07_boost.sh",
    "07b_boost_nowide.sh", "08_tbb.sh", "09_expat.sh", "09b_gmp.sh", "09c_mpfr.sh",
    "09d_cgal.sh", "09e_cereal.sh", "09f_qhull.sh",
]

h = hashlib.sha256()


def add(label, data):
    h.update(label.encode() + b"\0" + data + b"\0")


add("deps", json.dumps(lock["deps"], sort_keys=True).encode())
add("toolchain", json.dumps(lock["toolchain"], sort_keys=True).encode())
add("common.sh", (ROOT / "scripts/lib/common.sh").read_bytes())
for step in DEP_STEPS:
    add(step, (ROOT / "scripts/steps" / step).read_bytes())

if mode == "engine":
    tag = lock["upstream"]["tag"]
    upstream = {key: lock["upstream"].get(key) for key in ("repo", "tag", "commit")}
    add("upstream", json.dumps(upstream, sort_keys=True).encode())
    add("engine", json.dumps(lock["engine"], sort_keys=True).encode())
    inputs = [
        ROOT / "patches" / tag,
        REPO / "abi",
        ROOT / "shim",
        ROOT / "scripts/build-core.sh",
        ROOT / "scripts/package-xcframework.sh",
        ROOT / "scripts/lib",
        ROOT / "scripts/steps",
    ]
    for base in inputs:
        if not base.exists():
            continue
        files = [base] if base.is_file() else sorted(p for p in base.rglob("*") if p.is_file())
        for path in files:
            if path.suffix == ".md" or path.name == ".DS_Store":
                continue
            add(str(path.relative_to(REPO)), path.read_bytes())
elif mode != "deps":
    sys.exit("usage: hash-inputs.py deps|engine")

print(h.hexdigest())
