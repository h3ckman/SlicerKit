#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Compare the upstream slicer's latest stable release with the one in engine.lock.json.
# Prints key=value lines (for $GITHUB_OUTPUT): latest, current, commit, newer.
# GitHub's "latest release" excludes drafts and pre-releases (alphas, betas, RCs).
# Works for any engine repo: the upstream repo and its tag prefix ("v" for OrcaSlicer,
# "version_" for PrusaSlicer) come from engine.lock.json.
# Needs the GitHub CLI (`gh`) with a token, and jq; read-only, safe to run anywhere.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LOCK="$ROOT/engine.lock.json"

REPO=$(jq -r .upstream.repo "$LOCK")
CURRENT=$(jq -r .upstream.tag "$LOCK")
PREFIX=$(jq -r '.upstream.tag_prefix // ""' "$LOCK")

LATEST=$(gh api "repos/$REPO/releases/latest" --jq .tag_name)
COMMIT=$(gh api "repos/$REPO/commits/$LATEST" --jq .sha)

NEWER=false
if [ "$LATEST" != "$CURRENT" ]; then
    # Newer only if it sorts after the current tag (2.5.10 > 2.5.9), prefix stripped.
    TOP=$(printf '%s\n%s\n' "${CURRENT#"$PREFIX"}" "${LATEST#"$PREFIX"}" | sort -V | tail -1)
    [ "$TOP" = "${LATEST#"$PREFIX"}" ] && NEWER=true
fi

echo "latest=$LATEST"
echo "current=$CURRENT"
echo "commit=$COMMIT"
echo "newer=$NEWER"
