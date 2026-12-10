#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Print a SHA-256 over what the engine binary is built from: engine.lock.json without its
# binary block and notes (the OrcaSlicer release, the fork commit, the deployment target),
# the ABI (abi/), the shim and its CMake project, and the build scripts. Only files git
# tracks count, so the hash is the same on every machine. The Engine build workflow
# compares it with engine.lock.json's binary.inputs_hash. Needs jq.
set -euo pipefail
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
{
    jq -S 'del(.binary, .upstream.note)' engines/orca/engine.lock.json
    git ls-files -z abi engines/orca/shim \
        engines/orca/scripts/build-engine.sh \
        engines/orca/scripts/package-xcframework.sh \
        engines/orca/scripts/export-profiles.sh \
        | sort -z | xargs -0 shasum -a 256
} | shasum -a 256 | cut -d' ' -f1
