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


def validate(run_id):
    assert run_id.isdecimal() and len(run_id)<=14
    api = "actions/runs/"+run_id
    run = json.loads(gh(api))
    assert run["repository"]["id"]==1495442212 and run["head_branch"]=="main"
    assert run["path"]==".github/workflows/ios.yml" and run["conclusion"]=="success"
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
