"""Bind a local device export to actual Build 10 simulator artifacts. No release credentials."""
from pathlib import Path
import hashlib
import io
import json
import os
import struct
import subprocess
import zipfile


def gh(endpoint):
    return subprocess.check_output(["gh","api","repos/ilker-Akbal/DONER_LIMAN/"+endpoint],timeout=240)


def validate(run_id):
    assert run_id.isdecimal() and len(run_id) <= 14
    api = "actions/runs/"+run_id
    run = json.loads(gh(api))
    assert run["repository"]["id"]==1495442212 and run["head_branch"]=="main"
    assert run["path"]==".github/workflows/ios.yml" and run["conclusion"]=="success"
    assert run["actor"]["login"]=="ilker-Akbal" and run["event"]=="workflow_dispatch"
    tested, head = run["head_sha"], os.environ["GITHUB_SHA"]
    subprocess.run(["git","merge-base","--is-ancestor",tested,head],check=True)
    changed = subprocess.check_output(["git","diff","--name-only",tested,head],text=True).splitlines()
    allowed = {".github/workflows/ios.yml","ci/evidence10.py","ci/audit_ios.py","ci/sign.sh",
               "ci/ios/PriceTests/Catalog.swift","ci/test_consent.py","ci/prepare.sh","ci/sim.sh"}
    assert set(changed)<=allowed, "Game or native code changed since the tests"
    items = json.loads(gh(api+"/artifacts?per_page=100"))["artifacts"]
    proof = []
    targets = {"iPhone":("iPhone 17",1206,2622),"iPhoneMax":("iPhone 17 Pro Max",1320,2868),
               "iPad13":("iPad Pro 13-inch",2064,2752)}
    required = {lang+"-"+s for lang in ("tr","en") for s in
                ("levels","game","guidance","repaired","result","advanced","hint","menu",
                 "storage","settings","routes","orders","port")}
    required.update(("cold-new","cold-existing","en-dead-end","en-reopened"))
    for name,(model,w,h) in targets.items():
        choices = [a for a in items if a["name"].startswith(name+"-"+tested+"-") and not a["expired"]]
        item=max(choices,key=lambda a:int(a["name"].split("-")[-1]))
        data=gh("actions/artifacts/"+str(item["id"])+"/zip")
        assert "sha256:"+hashlib.sha256(data).hexdigest()==item["digest"]
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            evidence = json.loads(archive.read("simulator.json"))
            assert evidence["passed"] and evidence["bundleId"]=="com.donerliman.oyun"
            assert evidence["build"]==10 and evidence["source"]==tested
            dev,=evidence["devices"]
            assert dev["passed"] and dev["backgroundResume"] and dev["model"].startswith(model)
            assert dev["folder"]==name and dev["undoBalances"]==[2,1,0]
            shots=dev["screenshots"]
            assert len(shots)==len(required)==30 and shots[0]["name"]=="cold-new"
            assert required=={s["name"] for s in shots}
            assert dev["storageTests"]==["tr","en"] and len(dev["browserReturns"])==4
            assert dev["persistence"]["event"]=="pass"
            assert (dev.get("servicesOffline") or dev.get("outboundBlocked"))=={"play":True,"resume":True}
            for shot in shots:
                png=archive.read(name+"/"+shot["name"]+".png")
                assert struct.unpack(">II",png[16:24])==(w,h)
                assert hashlib.sha256(png).hexdigest()==shot["sha256"]
            proof.append(dict(model=dev["model"],runtime=dev["runtime"],count=len(shots),digest=item["digest"]))
    out=Path(os.environ["OUT"])
    out.mkdir(parents=True,exist_ok=True)
    (out/"build10-proof.json").write_text(json.dumps(dict(run=run_id,tested=tested,head=head,
        packagingChanges=changed,verified=proof),indent=2))


if __name__=="__main__":
    validate(os.environ["SIM_EVIDENCE"])
