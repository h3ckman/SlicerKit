#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Slices the golden cases with PrusaSlicer's own app, for PrusaGoldenTests (Tests/Golden/README.md).

    desktop-slice.py <fixtures folder> <output folder> [--app <PrusaSlicer.app>] [case ...]

<fixtures folder> is what `swift run conformance-fixtures --extended <folder>` writes. Each case
of Tests/Golden/cases.json becomes <output folder>/<case id>.gcode. The app must be the release
that engine.lock.json names. It gets a data folder of its own, so your settings stay as they are,
and in it the profiles that PrusaSlicer hasn't got, from scripts/build-engine.sh's macOS framework.
"""
import argparse, concurrent.futures, json, pathlib, plistlib, shutil, subprocess, sys, tempfile

ENGINE = pathlib.Path(__file__).resolve().parents[2]
BUNDLED = ENGINE / "build/macos/PrusaEngineCore.framework/Resources/PrusaResources/presets/prusacore"


class Failure(Exception):
    pass


class Desktop:
    """The app's command line, with a data folder of its own."""

    def __init__(self, app: pathlib.Path, data: pathlib.Path):
        self.app, self.data = app / "Contents/MacOS/PrusaSlicer", data

    def run(self, *arguments, writes: pathlib.Path):
        # Models come first: an option that takes several values would take them too.
        result = subprocess.run([self.app, *map(str, arguments), "--datadir", str(self.data)],
                                capture_output=True, text=True, errors="replace")
        if result.returncode != 0 or not writes.exists():
            raise Failure(f"PrusaSlicer wrote no {writes.name} (exit {result.returncode}):\n{(result.stdout + result.stderr)[-2000:]}")

    def profiles(self, printer: str):
        output = self.data / f"{printer}.json"
        self.run("--query-print-tool-filament-profiles", "--printer-profile", printer, "--output", output, writes=output)
        return json.loads(output.read_text())["print_profiles"]


def find(name: str, names) -> str:
    """The app's name for a profile, which has its condition after an @ that SlicerKit's leaves out."""
    found = [full for full in names if full.split("@")[0].strip() == name]
    if len(found) != 1:
        raise Failure(f"{len(found)} profiles are called {name}: {found}")
    return found[0]


def override(configuration: dict, key: str, text: str):
    """Sets one setting in a saved configuration, in the form it already has there."""
    holders = [group for group in configuration["configuration"].values() if key in group]
    if len(holders) != 1:
        raise Failure(f"{key} is in {len(holders)} groups of the saved configuration")
    old = holders[0][key]
    if isinstance(old, bool):
        new = {"1": True, "0": False}[text]
    elif isinstance(old, dict):
        new = {"value": float(text.rstrip("%")), "is_percent": text.endswith("%")}
    elif isinstance(old, (int, float, str)):
        new = type(old)(text)
    else:
        raise Failure(f"{key} is a list: teach desktop-slice.py to set it")
    holders[0][key] = new


def slice_case(desktop: Desktop, profiles, case: dict, fixtures: pathlib.Path, output: pathlib.Path):
    process = find(case["process"], [profile["name"] for profile in profiles])
    fitting = next(profile for profile in profiles if profile["name"] == process)
    selection = ["--printer-profile", case["printer"], "--print-profile", process,
                 "--tool-print-profile", fitting["tool_print_profiles"][0],
                 "--material-profile", find(case["filament"], fitting["filament_profiles"])]
    models = sorted((fixtures / case["model"]).glob("*.stl"))
    if not models:
        raise Failure(f"no models in {fixtures / case['model']}")
    if len(models) > 1:
        models.append("--merge")
    if case.get("overrides"):
        saved = desktop.data / f"{case['id']}.json"
        desktop.run(models[0], "--save", saved, *selection, writes=saved)
        configuration = json.loads(saved.read_text())
        for key, text in case["overrides"].items():
            override(configuration, key, text)
        saved.write_text(json.dumps(configuration))
        selection = ["--load", saved]
    file = output / f"{case['id']}.gcode"
    file.unlink(missing_ok=True)
    desktop.run(*models, "--slice", "--export-gcode", "--output", file, *selection, writes=file)
    print(f"{case['id']}: {file.stat().st_size // 1024} kB")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("fixtures", type=pathlib.Path)
    parser.add_argument("output", type=pathlib.Path)
    parser.add_argument("cases", nargs="*")
    upstream = json.loads((ENGINE / "engine.lock.json").read_text())["upstream"]
    version = upstream["tag"].removeprefix(upstream["tag_prefix"])
    parser.add_argument("--app", type=pathlib.Path, default=pathlib.Path(f"/Applications/PrusaSlicer-{version}.app"))
    options = parser.parse_args()

    have = plistlib.loads((options.app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    if not have.endswith(f"PrusaSlicer-{version}"):
        raise Failure(f"{options.app} is {have}, and engine.lock.json builds {version}")
    cases = json.loads((ENGINE / "Tests/Golden/cases.json").read_text())["cases"]
    unknown = set(options.cases) - {case["id"] for case in cases}
    if unknown:
        raise Failure(f"not in cases.json: {', '.join(sorted(unknown))}")
    cases = [case for case in cases if not options.cases or case["id"] in options.cases]
    options.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        data = pathlib.Path(folder)
        shutil.copytree(BUNDLED, data / "presets/local/prusacore")
        desktop = Desktop(options.app, data)
        # One at a time: the first run also copies the app's own profiles into the data folder.
        profiles = {printer: desktop.profiles(printer) for printer in sorted({case["printer"] for case in cases})}
        with concurrent.futures.ThreadPoolExecutor(3) as pool:
            running = [pool.submit(slice_case, desktop, profiles[case["printer"]], case, options.fixtures.resolve(),
                                   options.output.resolve()) for case in cases]
            for one in concurrent.futures.as_completed(running):
                one.result()


if __name__ == "__main__":
    try:
        main()
    except Failure as failure:
        sys.exit(f"desktop-slice.py: {failure}")
