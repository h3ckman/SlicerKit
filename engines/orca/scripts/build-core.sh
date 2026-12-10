#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SlicerKitOrca's engine binary from source: dependencies → OrcaSlicer's
# libslic3r → the SlicerKit ABI shim → one merged library per slice →
# build/OrcaEngineCore.xcframework.
# Local builds and CI run this same script.
#
#   scripts/build-core.sh                       # all iOS slices + XCFramework (first run: hours)
#   scripts/build-core.sh --slice ios-simulator # one slice; no packaging
#   scripts/build-core.sh --from 16             # resume at a step (see --list)
#   scripts/build-core.sh --only 16 --slice ios # one step for one slice
#
# Every step is idempotent: finished steps leave a sentinel file and are skipped.
# Delete the sentinel a step prints to force it to run again.
set -euo pipefail
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"

# number | script | description | per-slice?
STEPS=(
  "0|00_prerequisites.sh|Build tools (cmake, ninja, autotools) via Homebrew|no"
  "1|01_toolchain.sh|iOS CMake toolchain (ios-cmake, pinned)|no"
  "2|13_orcaslicer.sh|OrcaSlicer source at ORCA_TAG + patch series|no"
  "3|05_zlib.sh|zlib|yes"
  "4|06_libpng.sh|libpng|yes"
  "5|07_boost.sh|Boost (the long one: 20–40 min)|yes"
  "6|07b_boost_nowide.sh|boost::nowide|yes"
  "7|08_tbb.sh|oneTBB|yes"
  "8|09_expat.sh|expat|yes"
  "9|09b_gmp.sh|GMP (pure C, no assembly)|yes"
  "10|09c_mpfr.sh|MPFR|yes"
  "11|09d_cgal.sh|CGAL headers + CMake config|yes"
  "12|09e_cereal.sh|cereal headers|yes"
  "13|09f_qhull.sh|Qhull|yes"
  "14|09g_assimp.sh|Assimp (OrcaSlicer 2.5+ only)|yes"
  "15|13b_orca_deps.sh|Eigen, NLopt, libnoise, draco, libjpeg-turbo|yes"
  "16|14_orca_libslic3r.sh|OrcaSlicer libslic3r (~10 min)|yes"
  "17|20_shim.sh|SlicerKit ABI shim (shim/)|yes"
  "18|30_merge.sh|One libOrcaEngineCore.a per slice|yes"
  "19|15_orca_profiles.sh|Orca's vendor profiles → build/profiles/<tag>|no"
)

SLICE="all"; FROM=0; ONLY=-1
while [[ $# -gt 0 ]]; do
    case "$1" in
        --slice) SLICE="$2"; shift 2 ;;
        --from)  FROM="$2"; shift 2 ;;
        --only)  ONLY="$2"; shift 2 ;;
        --list)  for s in "${STEPS[@]}"; do IFS='|' read -r n f d _ <<< "$s"; printf '%3s  %-22s %s\n' "$n" "$f" "$d"; done; exit 0 ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
    esac
done

case "$SLICE" in
    all) SLICES=(ios-simulator ios) ;;
    ios|ios-simulator) SLICES=("$SLICE") ;;
    macos) echo "The macOS slice is planned for M1 (Boost and oneTBB need Darwin settings first)." >&2; exit 1 ;;
    *) echo "Unknown slice: $SLICE (all, ios, ios-simulator)" >&2; exit 1 ;;
esac

run() {   # run <slice> <number> <script> <description>
    local slice="$1" n="$2" f="$3" d="$4"
    [ "$ONLY" -ne -1 ] && [ "$ONLY" -ne "$n" ] && return 0
    [ "$n" -lt "$FROM" ] && return 0
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Step $n [$slice]: $d"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    SK_SLICE="$slice" bash "$SCRIPTS/steps/$f"
}

START=$(date +%s)
# Slice-independent steps run once (the first slice's settings are fine for them).
for s in "${STEPS[@]}"; do
    IFS='|' read -r n f d per <<< "$s"
    [ "$per" = "no" ] && [ "$n" -le 2 ] && run "${SLICES[0]}" "$n" "$f" "$d"
done
for slice in "${SLICES[@]}"; do
    for s in "${STEPS[@]}"; do
        IFS='|' read -r n f d per <<< "$s"
        [ "$per" = "yes" ] && run "$slice" "$n" "$f" "$d"
    done
done
for s in "${STEPS[@]}"; do
    IFS='|' read -r n f d per <<< "$s"
    [ "$per" = "no" ] && [ "$n" -gt 2 ] && run "${SLICES[0]}" "$n" "$f" "$d"
done

if [ "$SLICE" = "all" ] && [ "$ONLY" -eq -1 ]; then
    bash "$SCRIPTS/package-xcframework.sh"
fi
echo ""
echo "Done in $(( ($(date +%s) - START) / 60 )) min."
