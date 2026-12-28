"""Permit a device-only export after the same Build 9 game passed both simulators."""
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import zipfile

def gh(endpoint):
    return subprocess.check_output(["gh","api","repos/ilker-Akbal/DONER_LIMAN/"+endpoint],timeout=100)


def verified_ipad_log(api, run):
    """The actual device scenario must pass. The artifact service can still fail separately."""
    assert run["run_attempt"] == 1 and run["conclusion"] == "failure"
    jobs = json.loads(gh(api+"/jobs"))["jobs"]
    failed, = [j for j in jobs if j["conclusion"] not in {"success","skipped"}]
    assert failed["name"] == "scenarios (iPad)" and failed["conclusion"] == "failure"
    assert all(any(j["name"] == n and j["conclusion"] == "success" for j in jobs)
               for n in ("simulator","scenarios (iPhoneMax)"))
    steps = {s["name"]: s["conclusion"] for s in failed["steps"]}
    assert steps.get("Run bilingual simulator scenarios") == "success"
    assert {k for k,v in steps.items() if v != "success"} == {"Save device evidence"}
    with zipfile.ZipFile(io.BytesIO(gh(api+"/logs"))) as z:
        path, = [p for p in z.namelist() if p.endswith("_scenarios (iPad).txt")]
        lines = [s.split("Z ",1)[-1].strip() for s in z.read(path).decode("utf-8-sig").splitlines()
                 if "iPad (A16) " in s or "##[error]" in s]
    assert lines[-1] == "##[error]Failed to CreateArtifact: Unable to make request: ENOTFOUND"
    assert lines[0].endswith("iOS-26-5") and lines[2].endswith("installed, starting play")
    assert lines[3:-1] == ["iPad (A16) "+s for s in (
        "network play","launch play","shot cold-new","bridge offline","shot tr-shop","shot en-free",
        "move T1","move R1","move R0","shot en-undo","move T2","shot en-loss","shot en-guidance",
        "move R1","background","paused","foreground board retained","move R0","shot en-result",
        "network before_stop","relaunch","network resume","launch resume","shot cold-existing",
        "bridge offline","network after_reopen","pass persisted")]
    digest = hashlib.sha256(("\n".join(lines)+"\n").encode()).hexdigest()
    return dict(model="iPad (A16)",runtime="26.5",job=failed["id"],testStep="success",
                logSha256=digest,pngArchiveAvailable=False,archiveError="ENOTFOUND")


def validate(run_id):
    assert run_id.isdecimal() and len(run_id)<=14
    api = "actions/runs/"+run_id
    run = json.loads(gh(api))
    assert run["repository"]["id"]==1495442212 and run["head_branch"]=="main"
    assert run["path"]==".github/workflows/ios.yml" and run["status"]=="completed"
    assert run["actor"]["login"]=="ilker-Akbal" and run["event"]=="workflow_dispatch"
    tested, head = run["head_sha"], os.environ["GITHUB_SHA"]
    subprocess.run(["git","merge-base","--is-ancestor",tested,head],check=True)
    files = subprocess.check_output(["git","diff","--name-only",tested,head],text=True).splitlines()
    allowed = {".github/workflows/ios.yml","ci/evidence9.py","ci/audit_ios.py","ci/integrate.py",
               "ci/ad_settings.py","ci/prepare.sh","ci/ios/DLProducts.storekit","ci/sign.sh",
               "ci/project.py","ci/apple_arch.py","ci/ios/Package.swift","ci/ios/PriceTests/Catalog.swift"}
    assert set(files)<=allowed, "Change outside release packaging, repeat simulator tests"
    items = json.loads(gh(api+"/artifacts?per_page=100"))["artifacts"]
    verified = []
    for name in ["iPhoneMax","iPad"]:
        if name == "iPad" and run["conclusion"] != "success":
            verified.append(verified_ipad_log(api,run))
            continue
        artifact, = [a for a in items if a["name"]==f"{name}-{tested}-{run['run_attempt']}" and not a["expired"]]
        data = gh(f"actions/artifacts/{artifact['id']}/zip")
        assert "sha256:"+hashlib.sha256(data).hexdigest()==artifact["digest"]
        with zipfile.ZipFile(io.BytesIO(data)) as package:
            evidence = json.loads(package.read("simulator.json"))
            assert evidence["bundleId"]=="com.donerliman.oyun" and evidence["passed"]
            device, = evidence["devices"]
            assert device["folder"]==name and device["passed"] and device["backgroundResume"]
            assert device["model"]==("iPhone 17 Pro Max" if name=="iPhoneMax" else "iPad (A16)")
            required = {"cold-new","cold-existing","tr-shop","en-free","en-undo","en-guidance","en-loss","en-result"}
            assert {s["name"] for s in device["screenshots"]}==required
            for shot in device["screenshots"]:
                png = package.read(name+"/"+shot["name"]+".png")
                assert hashlib.sha256(png).hexdigest()==shot["sha256"]
            verified.append(dict(model=device["model"],runtime=device["runtime"],digest=artifact["digest"]))
    out=Path(os.environ["OUT"])
    out.mkdir(parents=True,exist_ok=True)
    (out/"build9-proof.json").write_text(json.dumps(dict(run=run_id,tested=tested,head=head,
            packagingChanges=files,verified=verified),indent=2))


if __name__=="__main__":
    validate(os.environ["SIM_EVIDENCE"])
