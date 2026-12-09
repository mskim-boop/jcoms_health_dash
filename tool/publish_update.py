"""Build the Windows dashboard and publish it, so every dashboard PC can update itself.

    python tool/publish_update.py --note "알림 창 개선"   build, zip, publish as a GitHub release
    python tool/publish_update.py --hub http://192.168.0.10:8770   upload straight to a hub on this LAN
    python tool/publish_update.py --zip-only            build and zip only (for a first install by hand)

By default the zip goes to a GitHub release (tag dashboard-<commit>) of this public repository; the
hub PC fetches the latest release within about 5 minutes (server/dashboard_feed.py in MedicalRadar),
so this PC may be anywhere with internet. Needs the gh CLI, signed in with push rights.

Every build is signed with this PC's private key (%USERPROFILE%/.medicalradar/dashboard-signing-key.pem,
RSA-3072; needs the Python package cryptography). The hub and the dashboards' installer accept only
builds whose signature matches the public key built into them, so a forged release, a hijacked
GitHub account or a tampered download on the LAN cannot install anything. Keep the key file on this
PC only and back it up offline; a new key means new hub and dashboard builds installed by hand.

The zip (build/update/dashboard-<commit>.zip) holds the Release folder, the Visual C++ runtime DLLs
and version.txt with the commit. Dashboards compare that with their own version.txt and offer
"새 버전 업데이트"; the hub keeps the newest three builds (server/dashboard_store.py in MedicalRadar).
With --hub, this PC must be in that hub's --api-allow list.
"""

import argparse
import base64
import os
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RELEASE = ROOT / "build" / "windows" / "x64" / "runner" / "Release"
REPO = "mskim-boop/jcoms_health_dash"
KEY = Path(os.environ.get("USERPROFILE", str(Path.home()))) / ".medicalradar" / "dashboard-signing-key.pem"
RUNTIME = ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"]
# changed by every local build or pub get; not part of what is shipped
NOISE = ("pubspec.lock", "windows/flutter/", "analysis_options.yaml")


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout.rstrip()


def flutter():
    for candidate in (os.environ.get("FLUTTER"), shutil.which("flutter"),
                      r"C:\Users\JCOMS_Lab2\dev\flutter\bin\flutter.bat"):
        if candidate and Path(candidate).is_file():
            return candidate
    sys.exit("flutter not found: set FLUTTER to flutter.bat")


def version(allow_dirty):
    dirty = [line[3:] for line in git("status", "--porcelain", "--untracked-files=no").splitlines()
             if not line[3:].replace("\\", "/").startswith(NOISE)]
    if dirty and not allow_dirty:
        sys.exit("uncommitted changes (commit first, or --allow-dirty):\n  " + "\n  ".join(dirty))
    return git("rev-parse", "--short=7", "HEAD") + ("-dirty" if dirty else "")


def build():
    subprocess.run([flutter(), "build", "windows", "--release"], cwd=ROOT, check=True)
    # flutter rewrites analysis_options.yaml on some setups; keep the committed one
    subprocess.run(["git", "checkout", "--", "analysis_options.yaml"], cwd=ROOT, capture_output=True)


def make_zip(name):
    if not (RELEASE / "rhc_monitor_v2.exe").is_file():
        sys.exit(f"no build in {RELEASE}")
    out = ROOT / "build" / "update" / f"dashboard-{name}.zip"
    out.parent.mkdir(parents=True, exist_ok=True)
    system = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(RELEASE.rglob("*")):
            rel = path.relative_to(RELEASE).as_posix()
            if path.is_file() and not rel.lower().startswith("records/"):
                archive.write(path, rel)
        for dll in RUNTIME:
            if not (RELEASE / dll).is_file() and (system / dll).is_file():
                archive.write(system / dll, dll)
        archive.writestr("version.txt", name + "\r\n")
    return out


def sign(path):
    """Write <zip>.sig (base64 RSA PKCS#1 v1.5 SHA-256 signature) and answer it."""
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding
    except ImportError:
        sys.exit("pip install cryptography (needed to sign builds)")
    if not KEY.is_file():
        sys.exit(f"signing key missing: {KEY} (only the development PC has it)")
    key = serialization.load_pem_private_key(KEY.read_bytes(), None)
    signature = base64.b64encode(key.sign(path.read_bytes(), padding.PKCS1v15(), hashes.SHA256())).decode()
    path.with_name(path.name + ".sig").write_text(signature, encoding="ascii")
    return signature


def upload(hub, path, note):
    req = urllib.request.Request(hub.rstrip("/") + "/api/dashboard", data=path.read_bytes())
    req.add_header("Content-Type", "application/octet-stream")
    req.add_header("X-MedicalRadar-Action", "dashboard")
    req.add_header("X-Note", urllib.parse.quote(note))
    req.add_header("X-Signature", path.with_name(path.name + ".sig").read_text(encoding="ascii"))
    try:
        with urllib.request.urlopen(req, timeout=300) as response:
            return response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        sys.exit(f"hub refused ({error.code}): {error.read().decode('utf-8', 'replace')}")
    except urllib.error.URLError as error:
        sys.exit(f"hub not reachable at {hub}: {error.reason}")


def publish_github(path, name, note):
    if name.endswith("-dirty"):
        sys.exit("a GitHub release must be a commit: commit first (or use --hub / --zip-only)")
    tag = f"dashboard-{name}"
    head = git("rev-parse", "HEAD")
    notes = note or "대시보드 업데이트"
    sig = path.with_name(path.name + ".sig")
    run = subprocess.run(["gh", "release", "create", tag, str(path), str(sig), "--repo", REPO, "--target", head,
                          "--title", f"대시보드 {name}", "--notes", notes, "--latest"],
                         cwd=ROOT, capture_output=True, text=True)
    if run.returncode:
        sys.exit(f"gh release create failed: {run.stderr.strip()}")
    return run.stdout.strip()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hub", help="upload straight to this hub (e.g. http://192.168.0.10:8770) instead of GitHub")
    ap.add_argument("--note", default="", help="shown in the dashboards' update dialog")
    ap.add_argument("--skip-build", action="store_true", help="zip the existing Release folder")
    ap.add_argument("--zip-only", action="store_true", help="do not upload")
    ap.add_argument("--allow-dirty", action="store_true")
    args = ap.parse_args()
    name = version(args.allow_dirty)
    if not args.skip_build:
        build()
    path = make_zip(name)
    sign(path)
    print(f"{path}  ({path.stat().st_size / 2**20:.1f} MB, version {name})")
    if args.zip_only:
        return
    if args.hub:
        print(upload(args.hub, path, args.note))
    else:
        print(publish_github(path, name, args.note))
        print("the hub takes it within about 5 minutes; dashboards show [새 버전 업데이트] within 10 more")


if __name__ == "__main__":
    main()
