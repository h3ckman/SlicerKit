#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Builds the slicing scoreboard (Forge D-41) from result files: a static page and its data.

    scripts/scoreboard/build.py --results <folder> --out <folder> [--repo h3ckman/SlicerKit]

Reads every *.json in --results (one file per run, as CI keeps them) of three kinds:
  - conformance reports from SlicerKitConformance (ConformanceReport: "checks", "fixtures")
  - bench runs from an engine's own bench tool (one model each: "engine", "model", "gcode")
  - G-code preview benchmarks from GCodeKitUITests (one renderer each: "renderer", "scrub", "orbit")
and writes to --out:
  index.html     the page: per engine and version, the latest checks and fixture measurements
  results.json   every run, flattened (one row per engine, version, platform, fixture, run)
  fixtures.csv   the same rows as CSV, for SQLite or DuckDB (`SELECT * FROM 'fixtures.csv'`)
  checks.csv     every check of every conformance run
  previews.csv   every preview benchmark (renderer, device, first frame, scrub, orbit, GPU memory)

Standard library only, so CI and anyone's machine can run it.
"""
import argparse
import csv
import html
import json
import pathlib
import sys
from collections import defaultdict

ROW_FIELDS = [
    "date", "kind", "engine", "engine_name", "version", "revision", "platform", "kit_version", "fixture", "profile",
    "triangles", "slice_seconds", "layers", "moves", "extruded_mm", "filament_mm", "filament_g", "estimated_seconds",
    "gcode_bytes", "normalized_sha256", "peak_memory_bytes", "checks_passed", "source",
]


def load(folder):
    """Every result file as (path, document); unreadable files are reported and skipped."""
    runs = []
    for path in sorted(pathlib.Path(folder).glob("**/*.json")):
        try:
            runs.append((path, json.loads(path.read_text(encoding="utf-8"))))
        except (OSError, ValueError) as error:
            print(f"skipping {path}: {error}", file=sys.stderr)
    return runs


def conformance_rows(path, report):
    engine = report["engine"]
    passed = not any(check["outcome"] == "failed" for check in report["checks"])
    base = {
        "date": report["date"], "kind": "conformance", "engine": engine["id"], "engine_name": engine["name"],
        "version": engine["version"], "revision": str(engine.get("revision", "")), "platform": report["platform"],
        "kit_version": report.get("kitVersion", ""), "checks_passed": passed, "source": path.name,
    }
    rows = []
    for fixture in report.get("fixtures", []):
        rows.append(dict(base, fixture=fixture["fixture"], profile=fixture.get("profile"),
                         triangles=fixture["triangles"], slice_seconds=fixture["sliceSeconds"], layers=fixture["layers"],
                         moves=fixture["moves"], extruded_mm=fixture["extrudedMillimeters"],
                         filament_mm=fixture["filamentMillimeters"], filament_g=fixture["filamentGrams"],
                         estimated_seconds=fixture["estimatedSeconds"], gcode_bytes=fixture["gcodeBytes"],
                         normalized_sha256=fixture["normalizedSHA256"], peak_memory_bytes=None))
    return rows


def bench_rows(path, run):
    engine = run["engine"]
    gcode = run.get("gcode", {})
    platform = run.get("platform", {})
    model = run.get("model", {})
    fixture = str(model.get("file", path.stem))
    fixture = fixture.split(":", 1)[1] if fixture.startswith("fixture:") else pathlib.Path(fixture).stem
    estimate = gcode.get("reported") or run.get("estimate", {})
    return [{
        "date": run.get("date") or path.name[:16], "kind": "bench", "engine": engine["id"],
        "engine_name": engine.get("name", engine["id"]), "version": engine.get("version", ""),
        "revision": str(engine.get("revision", "")),
        "platform": " ".join(str(platform.get(k, "")) for k in ("os", "os_version", "arch")).strip(),
        "kit_version": "", "fixture": fixture, "profile": ", ".join(run.get("profile", {}).get("files", [])) or None,
        "triangles": model.get("triangles"), "slice_seconds": run.get("slice_seconds") or run.get("timing", {}).get("total_s"),
        "layers": gcode.get("layers"), "moves": gcode.get("moves"), "extruded_mm": gcode.get("filament_mm"),
        "filament_mm": estimate.get("filament_mm"), "filament_g": estimate.get("filament_g"),
        "estimated_seconds": estimate.get("duration_s"), "gcode_bytes": gcode.get("bytes"), "normalized_sha256": None,
        "peak_memory_bytes": run.get("peak_memory_bytes"),
        "checks_passed": run.get("checks", {}).get("passed"), "source": path.name,
    }]


PREVIEW_FIELDS = [
    "date", "renderer", "device", "moves", "pixels", "first_frame_ms", "gpu_bytes",
    "scrub_median_ms", "scrub_p95_ms", "orbit_median_ms", "orbit_p95_ms", "source",
]


def preview_row(path, run):
    return {
        "date": run.get("date") or path.name[:16], "renderer": run["renderer"], "device": run.get("device", ""),
        "moves": run.get("moves"), "pixels": run.get("pixels"), "first_frame_ms": run.get("firstFrameMilliseconds"),
        "gpu_bytes": run.get("gpuBytes"),
        "scrub_median_ms": run["scrub"]["medianMilliseconds"], "scrub_p95_ms": run["scrub"]["p95Milliseconds"],
        "orbit_median_ms": run["orbit"]["medianMilliseconds"], "orbit_p95_ms": run["orbit"]["p95Milliseconds"],
        "source": path.name,
    }


def rows_and_checks(runs):
    rows, checks, reports, previews = [], [], [], []
    for path, document in runs:
        if isinstance(document, dict) and "checks" in document and "fixtures" in document and "engine" in document:
            rows += conformance_rows(path, document)
            reports.append((path, document))
            for check in document["checks"]:
                checks.append({"date": document["date"], "engine": document["engine"]["id"],
                               "version": document["engine"]["version"], "platform": document["platform"],
                               "id": check["id"], "outcome": check["outcome"], "detail": check.get("detail") or "",
                               "seconds": check["seconds"], "source": path.name})
        elif isinstance(document, dict) and "engine" in document and "gcode" in document:
            rows += bench_rows(path, document)
        elif isinstance(document, dict) and "renderer" in document and "scrub" in document:
            previews.append(preview_row(path, document))
        else:
            print(f"skipping {path}: not a conformance report, a bench run or a preview benchmark", file=sys.stderr)
    return rows, checks, reports, previews


def number(value, digits=1):
    if value is None or value == "":
        return "–"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, float):
        return f"{value:,.{digits}f}"
    return f"{value:,}" if isinstance(value, int) else html.escape(str(value))


def duration(seconds):
    if seconds is None:
        return "–"
    seconds = int(round(seconds))
    return f"{seconds // 3600}h {seconds % 3600 // 60}m" if seconds >= 3600 else f"{seconds // 60}m {seconds % 60}s"


def preview_section(previews):
    """The latest preview benchmark per renderer, device and plate size."""
    newest = {}
    for row in previews:
        key = (row["renderer"], row["device"], row["moves"])
        if key not in newest or str(row["date"]) > str(newest[key]["date"]):
            newest[key] = row
    if not newest:
        return []
    out = ["<h2>G-code preview renderers</h2>",
           "<p class=lede>GCodeKitUI's Metal renderer and the shared wgpu renderer (forge D-53) on the same plates "
           "and machines, offscreen: every frame waited for, so a frame's time is its CPU and GPU time together.</p>",
           "<table><thead><tr><th>Renderer</th><th>Device</th><th class=num>Moves</th><th class=num>First frame, ms</th>"
           "<th class=num>Scrub, median / p95 ms</th><th class=num>Orbit, median / p95 ms</th><th class=num>GPU MB</th>"
           "<th>Date</th></tr></thead><tbody>"]
    for row in sorted(newest.values(), key=lambda r: (r["device"], r["moves"] or 0, r["renderer"])):
        out.append(f"<tr><td>{html.escape(row['renderer'])}</td><td>{html.escape(row['device'])}</td>"
                   f"<td class=num>{number(row['moves'])}</td><td class=num>{number(row['first_frame_ms'])}</td>"
                   f"<td class=num>{number(row['scrub_median_ms'])} / {number(row['scrub_p95_ms'])}</td>"
                   f"<td class=num>{number(row['orbit_median_ms'])} / {number(row['orbit_p95_ms'])}</td>"
                   f"<td class=num>{number((row['gpu_bytes'] or 0) / 1e6)}</td><td>{html.escape(str(row['date'])[:10])}</td></tr>")
    out.append("</tbody></table>")
    return out


def page(rows, reports, repo, previews=()):
    """The latest conformance report per engine, version, and platform; the latest fixture rows for each."""
    latest = {}
    for path, report in reports:
        key = (report["engine"]["id"], report["engine"]["version"], report["engine"].get("revision"), report["platform"])
        if key not in latest or report["date"] > latest[key][1]["date"]:
            latest[key] = (path, report)
    by_fixture = defaultdict(list)
    newest = {}
    for row in rows:
        key = (row["engine"], row["version"], row["revision"], row["platform"], row["kind"], row["fixture"])
        if key not in newest or str(row["date"]) > str(newest[key]["date"]):
            newest[key] = row
    for row in newest.values():
        by_fixture[row["fixture"]].append(row)

    out = ["<!DOCTYPE html>", '<html lang="en">', "<!-- SPDX-License-Identifier: MPL-2.0 -->", "<head>",
           '<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">',
           "<title>SlicerKit scoreboard</title>", f"<style>{STYLE}</style>", "</head>", "<body>", "<main>",
           "<h1>SlicerKit scoreboard</h1>",
           "<p class=lede>Every engine, every version, the same fixtures: whether it passes SlicerKit’s conformance kit, "
           "and what its G-code measures. Built by CI from one data file per run. "
           f'Data: <a href="results.json">results.json</a> · <a href="fixtures.csv">fixtures.csv</a> · '
           f'<a href="checks.csv">checks.csv</a> (query with SQLite or DuckDB) · '
           f'<a href="https://github.com/{html.escape(repo)}">source</a>.</p>']

    out.append("<h2>Conformance</h2>")
    if not latest:
        out.append("<p>No conformance reports yet.</p>")
    else:
        out.append('<table><thead><tr><th scope=col>Engine</th><th scope=col>Version</th><th scope=col>Platform</th>'
                   '<th scope=col>Result</th><th scope=col class=num>Passed</th><th scope=col class=num>Failed</th>'
                   '<th scope=col class=num>Skipped</th><th scope=col>Run</th></tr></thead><tbody>')
        for (engine, version, revision, platform), (path, report) in sorted(latest.items()):
            counts = defaultdict(int)
            for check in report["checks"]:
                counts[check["outcome"]] += 1
            ok = counts["failed"] == 0
            failed = [c for c in report["checks"] if c["outcome"] == "failed"]
            detail = "".join(f"<li><code>{html.escape(c['id'])}</code>: {html.escape(c.get('detail') or '')}</li>" for c in failed)
            out.append(f"<tr><td>{html.escape(report['engine']['name'])}</td><td>{html.escape(version)} r{revision}</td>"
                       f"<td>{html.escape(platform)}</td><td><span class={'pass' if ok else 'fail'}>{'passes' if ok else 'fails'}</span>"
                       f"{'<ul>' + detail + '</ul>' if detail else ''}</td>"
                       f"<td class=num>{counts['passed']}</td><td class=num>{counts['failed']}</td>"
                       f"<td class=num>{counts['skipped']}</td><td>{html.escape(report['date'][:10])}</td></tr>")
        out.append("</tbody></table>")

    out.append("<h2>Fixtures</h2>")
    if not by_fixture:
        out.append("<p>No measurements yet.</p>")
    for fixture in sorted(by_fixture):
        out.append(f"<h3><code>{html.escape(fixture)}</code></h3>")
        out.append('<table><thead><tr><th scope=col>Engine</th><th scope=col>Platform</th><th scope=col>Source</th>'
                   '<th scope=col class=num>Layers</th><th scope=col class=num>Moves</th><th scope=col class=num>Filament (mm)</th>'
                   '<th scope=col class=num>Filament (g)</th><th scope=col class=num>Print time</th>'
                   '<th scope=col class=num>Slice time (s)</th><th scope=col class=num>G-code (KB)</th></tr></thead><tbody>')
        for row in sorted(by_fixture[fixture], key=lambda r: (r["engine"], r["version"], r["platform"])):
            kb = row["gcode_bytes"] / 1024 if row["gcode_bytes"] else None
            out.append(f"<tr><td>{html.escape(row['engine_name'])} {html.escape(row['version'])}</td>"
                       f"<td>{html.escape(row['platform'])}</td><td>{row['kind']}</td>"
                       f"<td class=num>{number(row['layers'])}</td><td class=num>{number(row['moves'])}</td>"
                       f"<td class=num>{number(row['filament_mm'])}</td><td class=num>{number(row['filament_g'], 2)}</td>"
                       f"<td class=num>{duration(row['estimated_seconds'])}</td><td class=num>{number(row['slice_seconds'], 2)}</td>"
                       f"<td class=num>{number(kb)}</td></tr>")
        out.append("</tbody></table>")
    out += preview_section(previews)
    out.append("<p class=note>Slice times come from whichever machine ran the suite (CI runners or a developer’s Mac), "
               "so compare them within a platform. Device classes join once real phones run the fixtures.</p>")
    out += ["</main>", "</body>", "</html>", ""]
    return "\n".join(out)


STYLE = """
:root { color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --pass: #1a7f37; --fail: #c4271c; }
@media (prefers-color-scheme: dark) { :root { --fg: #f5f5f7; --muted: #a1a1a6; --line: #424245; --pass: #3fb950; --fail: #ff6b5e; } }
body { font: 15px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; color: var(--fg); margin: 0; }
main { max-width: 72rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; }
h1 { font-size: 2rem; margin: 0 0 .5rem; } h2 { margin-top: 2.5rem; } h3 { margin-bottom: .5rem; }
.lede, .note { color: var(--muted); max-width: 48rem; }
table { border-collapse: collapse; width: 100%; margin: .5rem 0 1rem; font-variant-numeric: tabular-nums; }
th, td { text-align: left; padding: .4rem .6rem; border-bottom: 1px solid var(--line); vertical-align: top; }
th { font-weight: 600; color: var(--muted); font-size: .85rem; }
.num { text-align: right; }
.pass { color: var(--pass); font-weight: 600; } .fail { color: var(--fail); font-weight: 600; }
td ul { margin: .25rem 0 0; padding-left: 1.1rem; font-size: .85rem; }
a { color: inherit; }
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--results", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--repo", default="h3ckman/SlicerKit")
    arguments = parser.parse_args()
    rows, checks, reports, previews = rows_and_checks(load(arguments.results))
    out = pathlib.Path(arguments.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "results.json").write_text(json.dumps(rows, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    with open(out / "fixtures.csv", "w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=ROW_FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    with open(out / "checks.csv", "w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=["date", "engine", "version", "platform", "id", "outcome", "detail",
                                                  "seconds", "source"])
        writer.writeheader()
        writer.writerows(checks)
    with open(out / "previews.csv", "w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=PREVIEW_FIELDS)
        writer.writeheader()
        writer.writerows(previews)
    (out / "index.html").write_text(page(rows, reports, arguments.repo, previews), encoding="utf-8")
    print(f"{len(rows)} fixture rows and {len(checks)} checks from {len(reports)} reports → {out}")


if __name__ == "__main__":
    main()
