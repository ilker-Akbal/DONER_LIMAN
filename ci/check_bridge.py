"""Compile the iOS bridge against the same pinned SDK slices as the app, without signing."""
from pathlib import Path
import subprocess
import tempfile

from integrate import ROOT, SDKS, extract_sdk


def main():
    with tempfile.TemporaryDirectory() as tmp:
        for sdk, selection, target in [
            ("iphoneos", "ios-arm64", "arm64-apple-ios15.0"),
            ("iphonesimulator", "ios-arm64_x86_64-simulator", "arm64-apple-ios15.0-simulator"),
        ]:
            base = Path(tmp) / sdk
            for framework in SDKS:
                extract_sdk(base, framework, selection)
            sysroot = subprocess.check_output(["xcrun","--sdk",sdk,"--show-sdk-path"],text=True).strip()
            subprocess.run(["xcrun","clang","-fobjc-arc","-fmodules","-fsyntax-only",
                            "-target",target,"-isysroot",sysroot,"-F"+str(base/"SDK"),
                            str(ROOT/"DLBridge.m")],check=True)
            print("Checked", sdk, target)


if __name__ == "__main__":
    main()
