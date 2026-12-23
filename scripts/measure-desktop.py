#!/usr/bin/env python3
"""Measures the packaged desktop as a person meets it, and prints every raw sample as CSV.

Usage: scripts/measure-desktop.py [--runs 10] [<UILens-….zip>] > samples.csv
Works on a temporary copy of Samples/CleanPackage. All times are wall-clock seconds seen from outside
the desktop, by polling every 20 ms:
  launch         `open` returns control to macOS -> the desktop's first window, no project
  first-build    `uilens build` with no earlier build
  no-change      `uilens build` again
  connect        `open` with a built project -> the host is connected and its catalog accepted
  edit           a component is saved -> the new host is connected (debounce, build, relaunch)
  restart        the host is killed -> a new one is connected
"""
import glob, json, os, shutil, signal, subprocess, sys, tempfile, time

repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
arguments = sys.argv[1:]
runs = 10
if "--runs" in arguments:
    at = arguments.index("--runs")
    runs = int(arguments[at + 1])
    del arguments[at:at + 2]
version = subprocess.check_output([f"{repo}/scripts/version.sh"], text=True).strip()
archive = arguments[0] if arguments else f"{repo}/.build/package/UILens-{version}-macos-arm64.zip"

work = tempfile.mkdtemp(prefix="umeasure.", dir="/private/tmp")
project, state, app = f"{work}/CleanKit", f"{work}/state", f"{work}/UILens.app"
component = f"{project}/Sources/CleanKit/PriceTag.swift"
os.makedirs(f"{work}/tmp")
moved = {"UILENS_STATE_DIR": state, "TMPDIR": f"{work}/tmp/", "HOME": work, "CFFIXED_USER_HOME": work}


def until(condition, limit=300):
    end = time.monotonic() + limit
    while time.monotonic() < end:
        found = condition()
        if found:
            return found
        time.sleep(0.02)
    sys.exit("Timed out")


def desktop():
    found = subprocess.run(["pgrep", "-f", f"^{app}/Contents/MacOS/UILensApp"], capture_output=True, text=True).stdout.split()
    return int(found[0]) if found else None


def start(*options):
    began = time.monotonic()
    environment = [part for name, value in moved.items() for part in ("--env", f"{name}={value}")]
    subprocess.run(["open", "-g", "-n", app, *environment, "--args", *options], check=True)
    return began


def stop():
    pid = desktop()
    os.kill(pid, signal.SIGTERM)
    until(lambda: desktop() is None, 20)


def status():
    for path in glob.glob(f"{state}/projects/*/status.json"):
        try:
            return json.load(open(path))
        except (OSError, ValueError):
            pass
    return {}


def connected(other_than=None):
    now = status()
    return now.get("hostPID") if now.get("phase") == "succeeded" and now.get("hostPID") not in (None, other_than) else None


def sample(name, run, began):
    print(f"{name},{run},{time.monotonic() - began:.3f}", flush=True)


def uilens(*command):
    began = time.monotonic()
    subprocess.run([f"{app}/Contents/Helpers/uilens", *command], cwd=project, env={**os.environ, **moved}, check=True, stdout=subprocess.DEVNULL)
    return began


try:
    subprocess.run(["ditto", "-x", "-k", archive, work], check=True)
    shutil.copytree(f"{repo}/Samples/CleanPackage", project, ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    control = f"{work}/app-control"
    subprocess.run(["swiftc", "-O", "-o", control, f"{repo}/scripts/app-control.swift"], check=True)
    print("measure,run,seconds")

    def window():
        pid = desktop()
        return pid and int(subprocess.run([control, "windows", str(pid)], capture_output=True, text=True).stdout or 0)

    for run in range(1, runs + 1):
        began = start()
        until(window)
        sample("launch", run, began)
        stop()

    uilens("init", "--yes")
    for run in range(1, 4):
        sample("first-build", run, uilens("build", "--clean"))
    for run in range(1, runs + 1):
        sample("no-change", run, uilens("build"))

    for run in range(1, runs + 1):
        shutil.rmtree(f"{state}/projects", ignore_errors=True)
        began = start("--project", project)
        until(connected)
        sample("connect", run, began)
        if run < runs:
            stop()

    source = open(component).read()
    fonts = [".headline", ".title"]
    assert f"Text(title).font({fonts[0]})" in source
    for run in range(1, runs + 1):
        before = connected()
        changed = source.replace(f"Text(title).font({fonts[0]})", f"Text(title).font({fonts[run % 2]})")
        began = time.monotonic()
        with open(component, "w") as file:
            file.write(changed)
        until(lambda: connected(before))
        sample("edit", run, began)
        time.sleep(1)

    # The desktop leaves a host that keeps dying alone, so one crash per start of the desktop.
    for run in range(1, runs + 1):
        before = until(connected)
        began = time.monotonic()
        os.kill(before, signal.SIGKILL)
        until(lambda: connected(before))
        sample("restart", run, began)
        stop()
        if run < runs:
            shutil.rmtree(f"{state}/projects", ignore_errors=True)
            start("--project", project)
finally:
    if desktop():
        os.kill(desktop(), signal.SIGKILL)
    subprocess.run(["pkill", "-f", f"{work}/"])
    shutil.rmtree(work, ignore_errors=True)
