"""Verify the existing signing pair and import into a runner-only keychain.

Secrets are supplied to this step only. Never forward command output, private
bytes, passphrases, command lines or exceptions to the Actions log.
"""
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import secrets
import subprocess
import sys

from audit_ios import APP_ID, CERT, PROFILE, TEAM

OPENSSL = "/opt/homebrew/opt/openssl@3/bin/openssl"
status = {}
stage = "initialization"


def check(ok):
    if not ok:
        raise ValueError()


def call(args, data=b"", password=None):
    env = dict(os.environ)
    if password is not None:
        env["IMPORT_PASS"] = password
    result = subprocess.run(args, input=data, capture_output=True, env=env, timeout=40)
    check(result.returncode == 0)
    return result.stdout


def ssl(*args, data=b"", password=None):
    return call([OPENSSL, *args], data, password)


def verify(blob, password):
    global stage
    stage = "OpenSSL PKCS12 MAC verification"
    def read(*args):
        return ssl("pkcs12","-passin","env:IMPORT_PASS",*args,data=blob,password=password)
    read("-noout","-info")
    status["macVerified"] = True
    stage = "distribution certificate fingerprint"
    cert = read("-clcerts","-nokeys")
    der = ssl("x509","-outform","DER",data=cert)
    check(hashlib.sha256(der).hexdigest()==CERT)
    status["certificateSha256"] = CERT
    stage = "private key and certificate match"
    private = read("-nocerts","-noenc")
    pub = ssl("x509","-pubkey","-noout",data=cert)
    check(ssl("pkey","-pubout","-outform","DER",data=private) ==
          ssl("pkey","-pubin","-outform","DER",data=pub))
    status["privateKeyMatches"] = True
    return private, cert, der


def keychain_import(kc, blob, password):
    p = kc.parent/"import.p12"
    with p.open("xb") as f:
        f.write(blob)
    try:
        proc = subprocess.run(["/usr/bin/security","import",str(p),"-k",str(kc),
                               "-P",password,"-T","/usr/bin/codesign","-T","/usr/bin/security"],
                              capture_output=True, timeout=40)
        if proc.returncode == 0:
            return True
        check(b"MAC verification failed" in proc.stderr)
        return False
    finally:
        p.unlink(missing_ok=True)


def install(kc, profile):
    global stage
    os.umask(0o077)
    stage = "Base64 validation"
    password = os.environ.pop("P12_PASS")
    blob = base64.b64decode(os.environ.pop("P12_B64").strip(),validate=True)
    encoded = os.environ.pop("PROFILE_B64").strip()
    signed = base64.b64decode(encoded,validate=True)
    check(password and blob and signed)
    status["base64Decoded"] = True
    private, cert, der = verify(blob,password)
    stage = "profile CMS and authorized certificate"
    with profile.open("xb") as f:
        f.write(signed)
    p = plistlib.loads(call(["/usr/bin/security","cms","-D","-i",str(profile)]))
    check(p["UUID"].lower()==PROFILE and p["TeamIdentifier"]==[TEAM])
    check(p["Name"]=="Doner Liman App Store" and p["DeveloperCertificates"]==[der])
    check(p["Entitlements"]["application-identifier"]==APP_ID)
    status["profileMatches"] = True
    stage = "native keychain import"
    direct = keychain_import(kc,blob,password)
    status["securityAcceptedOriginal"] = direct
    if not direct:
        # Keychain can report a MAC error for a valid PBES2/AES PKCS12.
        # Rewrap the same identity in memory for this one import. The existing
        # secret and the source file are deliberately left untouched.
        stage = "temporary compatible PKCS12 encoding"
        access = password if password.isascii() else secrets.token_hex(32)
        status["samePasswordForImport"] = access == password
        wrapped = ssl("pkcs12","-export","-passout","env:IMPORT_PASS",
                      "-keypbe","PBE-SHA1-3DES","-certpbe","PBE-SHA1-3DES",
                      "-macalg","sha1","-iter","100000",
                      data=private+b"\n"+cert,password=access)
        check(verify(wrapped,access)[2]==der)
        stage = "compatible keychain import"
        check(keychain_import(kc,wrapped,access))
    status["securityImportOK"] = True
    stage = "record verified identity"
    # find-identity uses SHA-1 to identify the certificate, not for trust.
    (kc.parent/"leaf-id").write_text(hashlib.sha1(der).hexdigest().upper())


if __name__=="__main__":
    try:
        install(Path(sys.argv[1]),Path(sys.argv[2]))
    except Exception:
        status["failedAt"]=stage
    print("Identity validation:",json.dumps(status))
    (Path(os.environ["OUT"])/"identity.json").write_text(json.dumps(status,indent=2)+"\n")
    sys.exit(int("failedAt" in status))
