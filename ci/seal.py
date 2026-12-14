"""Seal an audited IPA for download from a public CI run. No signing keys required."""
import base64
import hmac
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile


def openssl_path():
    for root in ("/opt/homebrew", "/usr/local"):
        path = Path(root, "opt/openssl@3/bin/openssl")
        if path.is_file():
            return str(path)
    raise RuntimeError("Homebrew OpenSSL 3 is required")


def seal(ipa, output, recipient, openssl):
    # Exactly RSA-3072 SubjectPublicKeyInfo, exponent 65537. Never read key paths from inputs.
    public = base64.b64decode(recipient, validate=True)
    prefix = bytes.fromhex("308201a2300d06092a864886f70d01010105000382018f003082018a0282018100")
    if (len(public) != 422 or not public.startswith(prefix) or public[len(prefix)] < 128
            or not public.endswith(bytes.fromhex("0203010001"))):
        raise ValueError("Expected an RSA-3072 transport recipient")
    size = ipa.stat().st_size
    if size == 0:
        raise ValueError("Empty input")

    def run(data, *args):
        return subprocess.run([openssl, *args], input=data, capture_output=True, check=True).stdout

    # Independent random secrets for encryption and authentication, never on the command line.
    password, mac_key = secrets.token_bytes(32), secrets.token_bytes(32)
    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp, "recipient.der")
        key.write_bytes(public)
        wrapped = run(password + mac_key, "pkeyutl", "-encrypt", "-pubin", "-keyform", "DER",
                      "-inkey", str(key), "-pkeyopt", "rsa_padding_mode:oaep",
                      "-pkeyopt", "rsa_oaep_md:sha256", "-pkeyopt", "rsa_mgf1_md:sha256")
    ciphertext = run(password.hex().encode("ascii") + b"\n", "enc", "-aes-256-ctr", "-salt",
                     "-pbkdf2", "-iter", "200000", "-md", "sha256", "-pass", "stdin",
                     "-in", str(ipa))
    # CTR preserves length. Record the actual salt size across OpenSSL versions.
    salt_size = len(ciphertext) - size - len(b"Salted__")
    if len(wrapped) != 384 or salt_size not in (8, 16) or not ciphertext.startswith(b"Salted__"):
        raise ValueError("Unexpected OpenSSL envelope")
    header = b"DLIPA\x01" + bytes([salt_size]) + wrapped
    tag = hmac.new(mac_key, header, "sha256")
    tag.update(ciphertext)
    with output.open("xb") as target:
        target.write(header)
        target.write(ciphertext)
        target.write(tag.digest())


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: seal.py input.ipa output.ipa.sealed")
    try:
        seal(Path(sys.argv[1]), Path(sys.argv[2]), os.environ["RECIPIENT"], openssl_path())
    except Exception:
        sys.exit("IPA sealing failed. Check recipient, paths and OpenSSL 3.")
