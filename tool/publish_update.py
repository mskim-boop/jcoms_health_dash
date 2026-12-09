"""Build the Windows dashboard and put it on the MedicalRadar hub, so every dashboard PC can update itself.

    python tool/publish_update.py                       build, zip, upload to http://192.168.0.10:8770
    python tool/publish_update.py --note "알림 창 개선"   with a note the dashboards show
    python tool/publish_update.py --zip-only            build and zip only (for a first install by hand)

The zip (build/update/dashboard-<commit>.zip) holds the Release folder, the Visual C++ runtime DLLs
and version.txt with the commit. Dashboards compare that with their own version.txt and offer
"새 버전 업데이트"; the hub keeps the newest three builds (server/dashboard_store.py in MedicalRadar).
This PC must be in the hub's --api-allow list.
"""

import argparse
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


def upload(hub, path, note):
    req = urllib.request.Request(hub.rstrip("/") + "/api/dashboard", data=path.read_bytes())
    req.add_header("Content-Type", "application/octet-stream")
    req.add_header("X-MedicalRadar-Action", "dashboard")
    req.add_header("X-Note", urllib.parse.quote(note))
    try:
        with urllib.request.urlopen(req, timeout=300) as response:
            return response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        sys.exit(f"hub refused ({error.code}): {error.read().decode('utf-8', 'replace')}")
    except urllib.error.URLError as error:
        sys.exit(f"hub not reachable at {hub}: {error.reason}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hub", default="http://192.168.0.10:8770")
    ap.add_argument("--note", default="", help="shown in the dashboards' update dialog")
    ap.add_argument("--skip-build", action="store_true", help="zip the existing Release folder")
    ap.add_argument("--zip-only", action="store_true", help="do not upload")
    ap.add_argument("--allow-dirty", action="store_true")
    args = ap.parse_args()
    name = version(args.allow_dirty)
    if not args.skip_build:
        build()
    path = make_zip(name)
    print(f"{path}  ({path.stat().st_size / 2**20:.1f} MB, version {name})")
    if not args.zip_only:
        print(upload(args.hub, path, args.note))


if __name__ == "__main__":
    main()
