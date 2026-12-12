#!/usr/bin/env python3
"""iOS signing for Snoutbook without a Mac, through the App Store Connect API.

The Mac is gone (2026-08-01), and with it Xcode's "Automatic signing". This
script does the same three things Xcode did, from any machine with Python:

  check   Prove the API key works; show the bundle ID, distribution
          certificates, App Store profiles and the app record that exist.
  setup   Register com.snoutbook.app if missing, turn on Sign in with Apple
          for it, create an Apple Distribution
          certificate from a key generated HERE, create an App Store
          provisioning profile, and write everything the CI workflow needs
          into OUT_DIR (default ~/.config/pawid-signing, chmod 700).
  builds  List the latest uploaded builds and their processing state.

Needs: pip packages `pyjwt` and `cryptography`; an App Store Connect *Team*
API key with the **Admin** role (creating certificates needs it):
App Store Connect → Users and Access → Integrations → App Store Connect API.

  export ASC_KEY_ID=XXXXXXXXXX ASC_ISSUER_ID=xxxxxxxx-xxxx-...
  export ASC_KEY_PATH=~/.config/pawid-signing/AuthKey_XXXXXXXXXX.p8
  python3 tools/asc_signing.py check
  python3 tools/asc_signing.py setup

Nothing here prints a secret. `setup` writes them to files and lists the
GitHub secret each one belongs in (docs/06-operations/store-submission/testflight-ci.md).
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = "com.snoutbook.app"
APP_NAME = "Snoutbook"
PROFILE_NAME = "Snoutbook App Store"


def env(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        sys.exit(f"error: set {name} (see the docstring at the top of this file)")
    return value


def token() -> str:
    key = Path(os.path.expanduser(env("ASC_KEY_PATH"))).read_text()
    now = int(time.time())
    return jwt.encode(
        {"iss": env("ASC_ISSUER_ID"), "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": env("ASC_KEY_ID"), "typ": "JWT"},
    )


def call(method: str, path: str, body: dict | None = None) -> dict:
    url = path if path.startswith("http") else API + path
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Authorization", f"Bearer {token()}")
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")
        try:
            errs = json.loads(detail).get("errors", [])
            detail = "; ".join(f"{x.get('code')}: {x.get('detail')}" for x in errs) or detail
        except ValueError:
            pass
        sys.exit(f"error: {method} {path} -> HTTP {e.code}: {detail}")


def find_bundle_id() -> dict | None:
    data = call("GET", f"/bundleIds?filter[identifier]={BUNDLE_ID}&filter[platform]=IOS")["data"]
    # filter[identifier] is a prefix match; RunnerTests would also match.
    return next((b for b in data if b["attributes"]["identifier"] == BUNDLE_ID), None)


# Runner.entitlements asks for Sign in with Apple (App Review 4.8). An App
# Store profile only carries that entitlement when the App ID has the
# capability, and the IPA check in ios-testflight.yml fails the run without it.
SIWA = "APPLE_ID_AUTH"


def capabilities(bundle: dict) -> list[str]:
    data = call("GET", f"/bundleIds/{bundle['id']}/bundleIdCapabilities")["data"]
    return [c["attributes"]["capabilityType"] for c in data]


def ensure_siwa(bundle: dict) -> None:
    if SIWA in capabilities(bundle):
        print("Sign in with Apple: already enabled on the App ID")
        return
    call("POST", "/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities",
        "attributes": {"capabilityType": SIWA, "settings": [{
            "key": "APPLE_ID_AUTH_APP_CONSENT", "options": [{"key": "PRIMARY_APP_CONSENT"}]}]},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}}}}})
    print("Sign in with Apple: enabled on the App ID (the profile below includes it)")


def dist_certs() -> list[dict]:
    return call("GET", "/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=50")["data"]


def team_id_of(cert_b64: str) -> str:
    cert = x509.load_der_x509_certificate(base64.b64decode(cert_b64))
    ou = cert.subject.get_attributes_for_oid(NameOID.ORGANIZATIONAL_UNIT_NAME)
    return ou[0].value if ou else "?"


def cmd_check(_: argparse.Namespace) -> None:
    apps = call("GET", f"/apps?filter[bundleId]={BUNDLE_ID}")["data"]
    print(f"API key OK (issuer {env('ASC_ISSUER_ID')[:8]}…)")
    b = find_bundle_id()
    print(f"bundle ID {BUNDLE_ID}: {'registered (' + b['id'] + ')' if b else 'NOT registered'}")
    if b:
        print(f"Sign in with Apple on the App ID: {'yes' if SIWA in capabilities(b) else 'NO - run setup'}")
    print(f"app record: {apps[0]['attributes']['name'] + ' (' + apps[0]['id'] + ')' if apps else 'NONE - create it in App Store Connect (Apps → +)'}")
    certs = dist_certs()
    print(f"distribution certificates: {len(certs)}")
    for c in certs:
        a = c["attributes"]
        print(f"  {c['id']}  {a['name']}  expires {a['expirationDate'][:10]}  team {team_id_of(a['certificateContent'])}")
    profiles = call("GET", f"/profiles?filter[name]={urllib.request.quote(PROFILE_NAME)}")["data"]
    for p in profiles:
        a = p["attributes"]
        print(f"profile '{a['name']}': {a['profileState']}, expires {a['expirationDate'][:10]}")
    if not profiles:
        print(f"profile '{PROFILE_NAME}': none")


def cmd_setup(args: argparse.Namespace) -> None:
    out = Path(os.path.expanduser(args.out))
    out.mkdir(parents=True, exist_ok=True)
    out.chmod(0o700)
    p12_path = out / "pawid-distribution.p12"
    # With a certificate already made here, reuse it: a rename (new bundle ID)
    # only needs a new profile. --force makes a fresh certificate instead.
    reuse = p12_path.exists() and (out / "certificate-id").exists() and not args.force

    b = find_bundle_id()
    if not b:
        b = call("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": BUNDLE_ID, "name": APP_NAME, "platform": "IOS"}}})["data"]
        print(f"registered bundle ID {BUNDLE_ID} ({b['id']})")
    else:
        print(f"bundle ID {BUNDLE_ID} already registered ({b['id']})")
    # Before the profile: a profile only picks up capabilities the App ID has
    # when it is created.
    ensure_siwa(b)

    if reuse:
        cert = call("GET", f"/certificates/{(out / 'certificate-id').read_text().strip()}")["data"]
        team = team_id_of(cert["attributes"]["certificateContent"])
        print(f"reusing Apple Distribution certificate {cert['id']} (team {team}, "
              f"expires {cert['attributes']['expirationDate'][:10]})")
    else:
        # The private key is born here and never leaves this machine except inside
        # the password-protected .p12 that becomes a GitHub secret.
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        csr = (x509.CertificateSigningRequestBuilder()
               .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Snoutbook Distribution"),
                                        x509.NameAttribute(NameOID.COUNTRY_NAME, "IN")]))
               .sign(key, hashes.SHA256()))
        csr_pem = csr.public_bytes(serialization.Encoding.PEM).decode()
        cert = call("POST", "/certificates", {"data": {"type": "certificates", "attributes": {
            "certificateType": "DISTRIBUTION", "csrContent": csr_pem}}})["data"]
        der = base64.b64decode(cert["attributes"]["certificateContent"])
        team = team_id_of(cert["attributes"]["certificateContent"])
        print(f"created Apple Distribution certificate {cert['id']} for team {team}")

        password = secrets.token_urlsafe(24)
        # macOS `security import` cannot read OpenSSL-3-style PKCS#12 (AES/PBKDF2);
        # the legacy SHA1/3DES encoding is the one it accepts.
        enc = (serialization.PrivateFormat.PKCS12.encryption_builder()
               .kdf_rounds(50000)
               .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC)
               .hmac_hash(hashes.SHA1())
               .build(password.encode()))
        p12 = pkcs12.serialize_key_and_certificates(
            b"Snoutbook Distribution", key, x509.load_der_x509_certificate(der), None, enc)

    # An existing profile with this name would be tied to an older certificate.
    for p in call("GET", f"/profiles?filter[name]={urllib.request.quote(PROFILE_NAME)}")["data"]:  # same name, older cert
        call("DELETE", f"/profiles/{p['id']}")
        print(f"deleted stale profile {p['id']}")
    prof = call("POST", "/profiles", {"data": {"type": "profiles",
        "attributes": {"name": PROFILE_NAME, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": b["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
    print(f"created profile '{PROFILE_NAME}' ({prof['id']}), expires {prof['attributes']['expirationDate'][:10]}")

    files = {
        "pawid-appstore.mobileprovision": base64.b64decode(prof["attributes"]["profileContent"]),
        "team-id": team.encode(),
    }
    if not reuse:
        files.update({
            "pawid-distribution.p12": p12,
            "pawid-distribution.p12.password": password.encode(),
            "certificate-id": cert["id"].encode(),
        })
    for name, data in files.items():
        f = out / name
        f.write_bytes(data)
        f.chmod(0o600)
    print(f"\nwrote {', '.join(files)} to {out}")
    print("GitHub secrets (set by the repo owner; see testflight-ci.md):")
    print(f"  APPLE_TEAM_ID         = {team}")
    print(f"  IOS_PROFILE_NAME      = {PROFILE_NAME}")
    print("  IOS_DIST_P12_BASE64   = base64 of pawid-distribution.p12")
    print("  IOS_DIST_P12_PASSWORD = contents of pawid-distribution.p12.password")
    print("  IOS_PROFILE_BASE64    = base64 of pawid-appstore.mobileprovision")


def cmd_builds(_: argparse.Namespace) -> None:
    apps = call("GET", f"/apps?filter[bundleId]={BUNDLE_ID}")["data"]
    if not apps:
        sys.exit("no app record yet")
    builds = call("GET", f"/builds?filter[app]={apps[0]['id']}&sort=-uploadedDate&limit=10")["data"]
    for b in builds:
        a = b["attributes"]
        print(f"build {a['version']:>6}  {a['processingState']:<12} uploaded {a['uploadedDate'][:16]}  expired={a['expired']}")
    if not builds:
        print("no builds uploaded yet")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("check").set_defaults(fn=cmd_check)
    s = sub.add_parser("setup")
    s.add_argument("--out", default="~/.config/pawid-signing")
    s.add_argument("--force", action="store_true")
    s.set_defaults(fn=cmd_setup)
    sub.add_parser("builds").set_defaults(fn=cmd_builds)
    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
