"""Drive a disposable iOS QA export via simctl. Never touch a user's device."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import time
import uuid

BUNDLE = "com.donerliman.oyun"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-26-5"
MODELS = ["iPhone 17", "iPad (A16)"]
SCREENS = {f"{lang}-{page}" for lang in ("tr", "en")
           for page in ("settings", "menu", "port", "levels", "game", "hint", "guidance")}
SCREENS.update(("en-dead-end", "en-orders", "en-result", "en-repaired", "en-reopened"))


def sim(*args, timeout=60, check=True):
    proc = subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True,
                          timeout=timeout)
    if check and proc.returncode:
        raise RuntimeError(f"simctl {args[0]} failed: {proc.stderr.strip()}")
    return proc.stdout.strip()


def capture(udid, folder, name):
    png = folder / (name + ".png")
    sim("io", udid, "screenshot", str(png), timeout=35)
    data = png.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n") or len(data) < 4096:
        raise RuntimeError("Empty screenshot: " + name)
    width, height = struct.unpack(">II", data[16:24])
    if width >= height:
        raise RuntimeError("Expected portrait: " + name)
    return {"name": name, "width": width, "height": height,
            "sha256": hashlib.sha256(data).hexdigest()}


def launch(udid, folder, phase):
    with (folder / (phase + ".log")).open("wb") as log:
        return subprocess.Popen(
            ["xcrun", "simctl", "launch", "--console", udid, BUNDLE],
            stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
            env={**os.environ, "SIMCTL_CHILD_DONER_QA": phase})


def drive(udid, folder, result):
    events = None
    cursor = 0
    phase = "play"
    seen = set()
    foreground = False
    launched = False
    app = launch(udid, folder, phase)
    deadline = time.monotonic() + 300
    progress_limit = time.monotonic() + 90
    try:
        # A fresh simulator can finish creating the data container at first launch.
        data = None
        for _ in range(20):
            candidate = Path(sim("get_app_container", udid, BUNDLE, "data", check=False))
            if candidate.is_absolute() and candidate.is_dir():
                data = candidate
                break
            time.sleep(.5)
        if data is None:
            raise RuntimeError("No simulator app data container after launch")
        while time.monotonic() < min(deadline, progress_limit):
            time.sleep(.16)
            if events is None:
                events = next(data.rglob("qa-events.jsonl"), None)
            if events is None:
                if app.poll() is not None:
                    raise RuntimeError("Unexpected startup exit, inspect play.log")
                continue
            rows = events.read_bytes().split(b"\n")[:-1]  # only complete lines
            if len(rows) == cursor and app.poll() is not None:
                raise RuntimeError(f"Unexpected app exit, inspect {phase}.log")
            for raw in rows[cursor:]:
                cursor += 1
                row = json.loads(raw)
                with (folder / "qa-events.jsonl").open("ab") as evidence:
                    evidence.write(raw + b"\n")
                event, name = row["event"], row.get("name")
                print(result["model"], event, name, flush=True)
                progress_limit = time.monotonic() + 65
                if event == "fail":
                    raise RuntimeError("Scenario failure: " + str(name))
                if event == "launch":
                    result.setdefault("outboundBlocked", {})[phase] = row.get("offline", False)
                    if name != phase or row["platform"] != "iOS" or row["version"] != "0.6.0":
                        raise RuntimeError("Wrong phase, platform or build")
                    launched = True
                elif event == "shot":
                    if name not in SCREENS or name in seen:
                        raise RuntimeError("Unexpected screenshot: " + str(name))
                    shot = capture(udid, folder, name)
                    previous = result["screenshots"]
                    # Adjacent shots always represent different screens. A slow
                    # compositor or a system prompt may obscure the actual game.
                    if previous and shot["sha256"] == previous[-1]["sha256"]:
                        time.sleep(1)
                        shot = capture(udid, folder, name)
                        if shot["sha256"] == previous[-1]["sha256"]:
                            raise RuntimeError("Screen did not change: " + name)
                    previous.append(shot)
                    seen.add(name)
                    events.with_name("qa-ack.txt").write_text(name, encoding="utf8")
                elif event == "background":
                    sim("launch", udid, "com.apple.Preferences")
                    time.sleep(3)
                    sim("launch", udid, BUNDLE)
                elif event == "foreground":
                    foreground = True
                elif event == "relaunch":
                    if not (launched and foreground and phase == "play"):
                        raise RuntimeError("Missing first launch or lifecycle evidence")
                    sim("terminate", udid, BUNDLE)
                    app.wait(timeout=20)
                    phase = "resume"
                    launched = False
                    app = launch(udid, folder, phase)
                elif event == "pass":
                    if not launched or phase != "resume" or seen != SCREENS:
                        raise RuntimeError(f"Incomplete rerun or screenshots: {SCREENS - seen}")
                    result["persistence"] = row
                    result["backgroundResume"] = foreground
                    return
        raise TimeoutError(f"No scenario completion, last phase {phase}, {cursor} events")
    except Exception:
        try:
            sim("io", udid, "screenshot", str(folder / "failure.png"), timeout=12, check=False)
        except (OSError, subprocess.SubprocessError):
            pass
        raise
    finally:
        if app.poll() is None:
            sim("terminate", udid, BUNDLE, timeout=20, check=False)
            try:
                app.wait(timeout=10)
            except subprocess.TimeoutExpired:
                app.terminate()
                app.wait(timeout=5)


def run_device(model, app, out, result):
    types = json.loads(sim("list", "devicetypes", "-j"))["devicetypes"]
    runtimes = json.loads(sim("list", "runtimes", "-j"))["runtimes"]
    runtime = next((r for r in runtimes if r["identifier"] == RUNTIME and r["isAvailable"]), None)
    if runtime is None:
        raise RuntimeError("iOS 26.5 runtime unavailable: " +
                           ", ".join(r["identifier"] for r in runtimes if r["isAvailable"]))
    device = next((d for d in types if d["name"] == model), None)
    if device is None:
        raise RuntimeError("Missing device type: " + model)
    result.update(runtime=runtime["version"], runtimeBuild=runtime.get("buildversion"),
                  deviceType=device["identifier"])
    folder = out / model.split()[0]
    folder.mkdir(exist_ok=True)
    (folder / "qa-events.jsonl").write_bytes(b"")
    # Only shut down and delete the unique simulator created by this invocation.
    udid = str(uuid.UUID(sim("create", "DL-" + uuid.uuid4().hex[:10],
                             device["identifier"], RUNTIME))).upper()
    result["udid"] = udid
    try:
        boot = sim("bootstatus", udid, "-b", timeout=240)
        (folder / "boot.log").write_text(boot)
        sim("install", udid, str(app), timeout=120)
        drive(udid, folder, result)
    except Exception:
        # Capture crash/launch diagnostics before the disposable device disappears.
        try:
            log = sim("spawn", udid, "log", "show", "--last", "5m", "--style", "compact",
                      "--predicate", 'process == "DonerLiman"', timeout=30, check=False)
            (folder / "failure.log").write_text(log, encoding="utf8")
        except (OSError, subprocess.SubprocessError):
            pass
        raise
    finally:
        try:
            sim("shutdown", udid, check=False)
        finally:
            sim("delete", udid)


def main():
    app, out = (Path(s).resolve() for s in sys.argv[1:])
    out.mkdir(parents=True, exist_ok=True)
    report = {"bundleId": BUNDLE, "devices": [], "passed": False,
              "networkIsolation": "not_verified", "input": "Godot synthetic viewport touch"}
    for model in MODELS:
        result = {"model": model, "passed": False, "screenshots": []}
        report["devices"].append(result)
        try:
            with (app / "Info.plist").open("rb") as f:
                info = plistlib.load(f)
            if info["CFBundleIdentifier"] != BUNDLE or info["CFBundleShortVersionString"] != "0.6.0":
                raise RuntimeError("Unexpected simulator app")
            run_device(model, app, out, result)
            result["passed"] = True
        except Exception as exc:
            result["error"] = str(exc)
            print(model, str(exc), file=sys.stderr, flush=True)
        report["passed"] = len(report["devices"]) == len(MODELS) and all(
            d["passed"] for d in report["devices"])
        if len(report["devices"]) == len(MODELS) and all(
                d.get("outboundBlocked") == {"play": True, "resume": True} for d in report["devices"]):
            report["networkIsolation"] = "outbound_denied_per_app"
        (out / "simulator.json").write_text(json.dumps(report, indent=2) + "\n")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
