"""Drive a disposable iOS QA export via simctl. Never touch a user's device."""
import hashlib
from contextlib import suppress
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
FAST = os.getenv("FAST_INTEL") == "true"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-" + ("26-5" if FAST else "27-2")
REVIEW = os.getenv("REVIEW_SESSION") == "true"
STORE = os.getenv("STORE_SCREENS") == "true"
# Each folder is independent, including the two different iPhone captures.
DEVICES = [
    ("iPhone", ("iPhone 17",), (1206, 2622)) if STORE else ("iPhoneMax", ("iPhone 17 Pro Max",), (1320, 2868)),
    ("iPad", ("iPad (A16)",), (1640, 2360)),
]
if STORE:
    DEVICES[1:] = [
        ("iPhoneMax", ("iPhone 17 Pro Max",), (1320, 2868)),
        ("iPad13", ("iPad Pro 13-inch (M5)", "iPad Pro 13-inch (M4)"), (2064, 2752)),
    ]
if os.getenv("SIM_DEVICE"):
    DEVICES = [d for d in DEVICES if d[0] == os.environ["SIM_DEVICE"]]
    if len(DEVICES) != 1:
        raise ValueError("Invalid device selection")
LINKS = {f"{lang}-{kind}": f"https://ilker-akbal.github.io/doner-liman/{lang}/{kind}/"
         for lang in ("tr", "en") for kind in ("support", "privacy")}
SCREENS = {f"{lang}-{page}" for lang in ("tr", "en")
           for page in ("storage", "settings", "advanced", "routes", "menu", "port", "levels", "game", "hint",
                        "guidance", "orders", "repaired")}
SCREENS.update(("cold-new","cold-existing","en-dead-end", "en-result", "tr-result", "en-reopened"))


if not STORE:
    SCREENS = {"cold-new", "cold-existing","tr-shop", "en-free", "en-undo", "en-guidance","en-loss","en-result"}

if REVIEW:
    assert not STORE and FAST
    DEVICES = [("Review", ("iPhone 16 Pro Max",), (1320,2868))]
    RUNTIME = os.environ["REVIEW_RUNTIME"]
    assert RUNTIME in ("com.apple.CoreSimulator.SimRuntime.iOS-18-5", "com.apple.CoreSimulator.SimRuntime.iOS-18-6")
    prices = {p["productID"].removeprefix(BUNDLE+"."): "₺"+p["displayPrice"].replace(".", ",")
              for p in json.loads((Path(__file__).parent/"ios/DLProducts.storekit").read_text())["products"]}
    assert len(prices)==8
    SCREENS = {"tr-"+s for s in prices}


def sim(*args, timeout=60, check=True):
    proc = subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True,
                          timeout=timeout)
    if check and proc.returncode:
        raise RuntimeError(f"simctl {args[0]} failed: {proc.stderr.strip()}")
    return proc.stdout.strip()


def capture(udid, folder, name, previous):
    png = folder / (name + ".png")
    # Re-opening the port should show the same purchase after a cold launch.
    same_port = previous and (previous["name"], name) == ("en-repaired", "en-reopened")
    for attempt in range(2):
        try:
            sim("io", udid, "screenshot", str(png), timeout=140)
            data = png.read_bytes()
            digest = hashlib.sha256(data).hexdigest()
            if not data.startswith(b"\x89PNG\r\n\x1a\n") or len(data) <= 40000:
                raise RuntimeError("Empty screenshot: " + name)
            if previous and not same_port and previous["sha256"] == digest:
                raise RuntimeError("Duplicate screenshot: " + name)
            width, height = struct.unpack(">II", data[16:24])
            if width >= height:
                raise RuntimeError("Expected portrait: " + name)
            return {"name": name, "width": width, "height": height,
                    "source": "simctl", "sha256": digest}
        except (OSError, RuntimeError, subprocess.TimeoutExpired):
            if attempt:
                raise
            print("Retrying screenshot", name, flush=True)
            png.unlink(missing_ok=True)
            time.sleep(1)


def launch(udid, folder, phase):
    child = {"SIMCTL_CHILD_DL_PRICE_REVIEW": "1"} if REVIEW else {
        "SIMCTL_CHILD_DONER_QA": phase, "SIMCTL_CHILD_DL_FAST": "yes" if FAST else "no",
        "SIMCTL_CHILD_DL_TOUR": "full" if STORE else "quick"}
    with (folder / (phase + ".log")).open("wb") as log:
        return subprocess.Popen(
            ["xcrun", "simctl", "launch", "--console", udid, BUNDLE],
            stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
            env={**os.environ, **child})


def drive(udid, folder, result):
    events = None
    cursor = 0
    phase = "play"
    seen = set()
    foreground = False
    launched = False
    app = launch(udid, folder, phase)
    deadline = time.monotonic() + 4200
    progress_limit = time.monotonic() + 420
    try:
        # A fresh simulator can finish creating the data container at first launch.
        data = None
        for _ in range(20):
            candidate = Path(sim("get_app_container", udid, BUNDLE, "data", timeout=120, check=False))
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
                    raise RuntimeError("Cold launch exited before first event")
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
                progress_limit = time.monotonic() + 420
                if event == "fail":
                    raise RuntimeError("Scenario failure: " + str(name))
                if event == "undo":
                    result.setdefault("undoBalances",[]).append(row["remaining"])
                elif event == "catalog" and REVIEW:
                    if row["prices"] != prices or name != "StoreKit":
                        raise RuntimeError("StoreKit prices differ from the Turkish local catalog")
                    result["storekit"] = row["prices"]
                elif event == "quote" and REVIEW:
                    if not result.get("storekit") or not row["summary"].endswith(" · "+prices[name]):
                        raise RuntimeError("Unverified product or price")
                    result.setdefault("quotes",{})[name] = row["summary"]
                elif event == "cancel" and REVIEW:
                    result.setdefault("cancelled",[]).append(name)
                elif event == "reviewed" and REVIEW:
                    if seen != SCREENS or sorted(result["cancelled"]) != sorted(prices):
                        raise RuntimeError("Incomplete purchase confirmations")
                    return
                elif event == "network":
                    if not (row.get("servicesOffline") if FAST else row.get("denied")):
                        raise RuntimeError("Network test failed: " + name)
                    result.setdefault("networkProbes", []).append(row)
                elif event == "launch":
                    if not row.get("offline") or not result.get("networkProbes") or result["networkProbes"][-1]["name"] != phase:
                        raise RuntimeError("Missing network probe on " + phase)
                    result.setdefault("servicesOffline" if FAST else "outboundBlocked", {})[phase] = row["offline"]
                    if name != phase or row["platform"] != "iOS" or row["version"] != "1.0.0":
                        raise RuntimeError("Wrong phase, platform or build")
                    result.setdefault("launchMs", {})[phase] = row["ms"]
                    launched = True
                elif event == "storage":
                    if not row.get("simulatedLow") or not row.get("retry") or name not in ("tr", "en"):
                        raise RuntimeError("Invalid storage test")
                    result.setdefault("storageTests", []).append(name)
                elif event == "shot":
                    if name not in SCREENS or name in seen:
                        raise RuntimeError("Unexpected screenshot: " + str(name))
                    previous = result["screenshots"]
                    filename = name[3:] if REVIEW else name
                    if REVIEW and (filename not in result.get("quotes",{}) or row["page"]!="confirm"):
                        raise RuntimeError("No verified confirmation screen")
                    if not REVIEW and (not previous or previous[-1]["name"] in ("en-result","en-repaired")):
                        if not previous and name!="cold-new":
                            raise RuntimeError("First image must precede input")
                        if previous and previous[-1]["name"]=="en-repaired" and name!="cold-existing":
                            raise RuntimeError("Missing existing-save cold image")
                    shot = capture(udid, folder, filename, previous[-1] if previous else None)
                    if (shot["width"], shot["height"]) != result["nativeSize"]:
                        raise RuntimeError(f"Unexpected native dimensions: {shot}")
                    previous.append(shot)
                    seen.add(name)
                    events.with_name("qa-ack.txt").write_text(name, encoding="utf8")
                    progress_limit = time.monotonic() + 420
                elif event in ("background", "external"):
                    if event == "background":
                        sim("launch", udid, "com.apple.Preferences", timeout=150)
                    elif name not in LINKS or LINKS[name] != row.get("url"):
                        raise RuntimeError("Unexpected browser target")
                    # For external URLs only the real button and OS.shell_open
                    # send the app to the background. Never open a URL via simctl.
                    # Foreground only after Godot has recorded the actual iOS
                    # pause, even when SpringBoard is slow on a hosted Mac.
                    wait_start = time.monotonic()
                    end = wait_start+290
                    while time.monotonic()<end:
                        if any(json.loads(line)["event"] == "paused"
                               for line in events.read_bytes().split(b"\n")[cursor:-1]):
                            result.setdefault("pauseSeconds", {})[name or event] = round(time.monotonic()-wait_start, 2)
                            break
                        if app.poll() is not None:
                            raise RuntimeError("Console exited while waiting for pause: " + (name or event))
                        time.sleep(.25)
                    else:
                        raise RuntimeError("No fresh pause for " + (name or event))
                    time.sleep(4)
                    sim("launch", udid, BUNDLE, timeout=150)
                    progress_limit = time.monotonic()+420
                elif event == "returned":
                    if name not in LINKS or LINKS[name] != row.get("url") or not row.get("saveVerified"):
                        raise RuntimeError("Browser return check failed")
                    result.setdefault("browserReturns", {})[name] = row["url"]
                elif event == "foreground":
                    foreground = True
                elif event == "relaunch":
                    if not (launched and foreground and phase == "play"):
                        raise RuntimeError("Missing first launch or lifecycle evidence")
                    sim("terminate", udid, BUNDLE, timeout=150)
                    # terminate succeeded. A stale simctl console must not
                    # block the independent resume process and its own log.
                    try:
                        app.wait(timeout=30)
                    except subprocess.TimeoutExpired:
                        app.terminate()
                        with suppress(subprocess.TimeoutExpired):
                            app.wait(timeout=5)
                    phase = "resume"
                    launched = False
                    app = launch(udid, folder, phase)
                    progress_limit = time.monotonic()+420
                elif event == "pass":
                    if not launched or phase != "resume" or seen != SCREENS:
                        raise RuntimeError(f"Incomplete rerun or screenshots: {SCREENS - seen}")
                    probes = [p["name"] for p in result["networkProbes"]]
                    if probes != ["play", "before_stop", "resume", "after_reopen"]:
                        raise RuntimeError("Incomplete offline checks")
                    if STORE and result.get("undoBalances") != [2,1,0]:
                        raise RuntimeError("Missing three paid rollbacks")
                    if STORE and result.get("browserReturns") != LINKS:
                        raise RuntimeError("Missing browser round trip")
                    if STORE and result.get("storageTests") != ["tr", "en"]:
                        raise RuntimeError("Missing bilingual save warnings")
                    result["persistence"] = row
                    result["backgroundResume"] = foreground
                    return
        raise TimeoutError(f"No scenario completion, last phase {phase}, {cursor} events")
    except Exception as exc:
        result["consoleExitCodeBeforeCleanup"] = app.poll()
        result["lastPhase"] = phase
        result["eventsRead"] = cursor
        print(result["model"], "scenario stopped:", str(exc), flush=True)
        try:
            if not REVIEW:
                sim("io", udid, "screenshot", str(folder / "failure.png"), timeout=90, check=False)
        except (OSError, subprocess.SubprocessError):
            pass
        raise
    finally:
        if app.poll() is None:
            with suppress(subprocess.SubprocessError, OSError):
                sim("terminate", udid, BUNDLE, timeout=90, check=False)
            try:
                app.wait(timeout=10)
            except subprocess.TimeoutExpired:
                app.terminate()
                with suppress(subprocess.TimeoutExpired):
                    app.wait(timeout=5)


def install(udid, app, folder, result):
    # A new runtime may still be initializing its installation services after
    # bootstatus. Do not mistake a slow simctl client for a missing install.
    start = time.monotonic()
    log = folder / "install.log"

    def record(message):
        line = f"{time.monotonic() - start:.1f}s {message}"
        print(result["model"], line, flush=True)
        with log.open("a", encoding="utf8") as f:
            print(line, file=f)

    record("booting "+RUNTIME)
    boot = sim("bootstatus", udid, "-b", timeout=900)
    (folder / "boot.log").write_text(boot)
    record("bootstatus complete, installing simulator app")
    try:
        sim("install", udid, str(app), timeout=600)
    except subprocess.TimeoutExpired:
        # simctl can lose its reply even after the simulator finished writing.
        # Only continue with the exact pack from this job on our new device.
        record("install timed out, checking installed pack")
        container = Path(sim("get_app_container", udid, BUNDLE, "app", timeout=120))
        if not container.is_absolute() or (
                (container / "DonerLiman.pck").read_bytes() != (app / "DonerLiman.pck").read_bytes()):
            raise RuntimeError("Simulator install not confirmed")
        record("installed pack matches this export")
    result["bootAndInstallSeconds"] = round(time.monotonic() - start, 1)
    record("installed, starting play")


def run_device(models, app, out, result):
    types = json.loads(sim("list", "devicetypes", "-j"))["devicetypes"]
    runtimes = json.loads(sim("list", "runtimes", "-j"))["runtimes"]
    runtime = next((r for r in runtimes if r["identifier"] == RUNTIME and r["isAvailable"]), None)
    if runtime is None:
        raise RuntimeError(RUNTIME + " runtime unavailable: " +
                           ", ".join(r["identifier"] for r in runtimes if r["isAvailable"]))
    device = next((d for model in models for d in types if d["name"] == model), None)
    if device is None:
        raise RuntimeError(f"Missing device type: {models}. Available: {[d['name'] for d in types]}")
    result.update(model=device["name"], runtime=runtime["version"], runtimeBuild=runtime.get("buildversion"),
                  deviceType=device["identifier"])
    folder = out / result["folder"]
    folder.mkdir(exist_ok=True)
    (folder / "qa-events.jsonl").write_bytes(b"")
    # Only shut down and delete the unique simulator created by this invocation.
    udid = str(uuid.UUID(sim("create", "DL-" + uuid.uuid4().hex[:10],
                             device["identifier"], RUNTIME))).upper()
    result["udid"] = udid
    try:
        install(udid, app, folder, result)
        drive(udid, folder, result)
    except Exception:
        # Capture crash/launch diagnostics before the disposable device disappears.
        try:
            log = sim("spawn", udid, "log", "show", "--last", "5m", "--style", "compact",
                      "--predicate", 'process == "DonerLiman"', timeout=30, check=False)
            # Keep only diagnostic categories, not raw system or crash logs.
            result["runtimeSignals"] = {k: log.lower().count(k) for k in
                                        ("watchdog", "jetsam", "crash", "termination", "opengl", "exception")}
            crash_dir = Path.home() / "Library/Logs/DiagnosticReports"
            result["crashReports"] = []
            for item in crash_dir.glob("DonerLiman*.ips"):
                try:
                    data = json.loads(item.read_text().split("\n", 1)[1])
                    result["crashReports"].append({
                        "type": data.get("exception", {}).get("type"),
                        "signal": data.get("exception", {}).get("signal"),
                        "terminationNamespace": data.get("termination", {}).get("namespace"),
                        "terminationCode": data.get("termination", {}).get("code")})
                except (ValueError, IndexError, OSError):
                    continue
        except (OSError, subprocess.SubprocessError):
            pass
        raise
    finally:
        # Preserve the original scenario failure if teardown itself stalls.
        with suppress(subprocess.SubprocessError, OSError):
            sim("shutdown", udid, check=False, timeout=120)
        with suppress(subprocess.SubprocessError, OSError):
            sim("delete", udid, timeout=120)


def main():
    app, out = (Path(s).resolve() for s in sys.argv[1:])
    out.mkdir(parents=True, exist_ok=True)
    report = {"bundleId": BUNDLE, "devices": [], "passed": False,
              "source":os.environ["GITHUB_SHA"],"build":11,
              "networkIsolation": "not_verified", "input": "Godot synthetic viewport touch"}
    for folder, models, size in DEVICES:
        result = {"model": models[0], "folder": folder, "nativeSize": size,
                  "passed": False, "screenshots": []}
        report["devices"].append(result)
        try:
            with (app / "Info.plist").open("rb") as f:
                info = plistlib.load(f)
            if info["CFBundleIdentifier"] != BUNDLE or info["CFBundleShortVersionString"] != "1.0.0" or info["CFBundleVersion"] != "11":
                raise RuntimeError("Unexpected simulator app")
            if info.get("DLTestAdsEnabled") or not info.get("DLDemoMode") or info.get("DLAdsEnabled"):
                raise RuntimeError("Simulator ad isolation failed")
            if (app/"DLProducts.storekit").exists()!=REVIEW:
                raise RuntimeError("Wrong test bundle")
            run_device(models, app, out, result)
            result["passed"] = True
        except Exception as exc:
            result["error"] = str(exc)
            print(result["model"], str(exc), file=sys.stderr, flush=True)
        report["passed"] = len(report["devices"]) == len(DEVICES) and all(
            d["passed"] for d in report["devices"])
        if len(report["devices"]) == len(DEVICES) and all(
                d.get("outboundBlocked") == {"play": True, "resume": True} for d in report["devices"]):
            report["networkIsolation"] = "godot_tcp_udp_dns_denied"
        if FAST and report["passed"]:
            report["networkIsolation"] = "local_storekit_ads_disabled" if REVIEW else "store_and_ads_offline_only"
        (out / "simulator.json").write_text(json.dumps(report, indent=2) + "\n")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
