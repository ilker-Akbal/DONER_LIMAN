"""Prepare only the installed Godot 4.7.2 Android template in this directory."""
from pathlib import Path
import hashlib,json,os,sys,zipfile
root=Path(__file__).resolve().parent
out=root/"build"
version="4.7.2.stable"
pins=json.loads((root/"libraries.json").read_text(encoding="utf-8"))
for name,expected in pins["plugins"].items():
    if hashlib.sha256((root/"plugins"/name).read_bytes()).hexdigest()!=expected:
        raise RuntimeError("Plugin digest mismatch: "+name)
if not (out/'build.gradle').exists():
    source=Path(sys.argv[1]) if len(sys.argv)>1 else Path(os.environ['APPDATA'])/'Godot/export_templates'/version/'android_source.zip'
    with zipfile.ZipFile(source) as z:
        z.extractall(out)
(root/".build_version").write_text(version+"\n")
(out/".gdignore").touch()
def change(path,old,new):
    p=out/path
    data=p.read_text(encoding="utf-8")
    if new not in data:
        if old not in data:raise RuntimeError(f"Unexpected template {p}")
        p.write_text(data.replace(old,new),encoding="utf-8")
change("build.gradle","task copyAndRenameBinary(type: Copy) {","apply from: '../liman.gradle'\n\ntask copyAndRenameBinary(type: Copy) {")
