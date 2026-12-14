#!/usr/bin/env python3
"""Build and verify a universal, ad hoc-signed macOS ZIP."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
APP_NAME = "ClashGuardApp.app"
ARCHIVE_NAME = "ClashGuard-macOS-universal.zip"
RESOURCES = ("server.py", "dashboard.html")


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def make_zip(archive, files):
    with ZipFile(archive, "w") as output:
        for path, name in files:
            info = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if path.stat().st_mode & 0o111 else 0o100644) << 16
            output.writestr(info, path.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=ROOT / "build/package")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    build = args.build_dir.resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    run(
        "xcodebuild", "-project", "ClashGuardApp/ClashGuardApp.xcodeproj",
        "-scheme", "ClashGuardApp", "-configuration", "Release",
        "-destination", "generic/platform=macOS", "-derivedDataPath", str(build),
        "-disableAutomaticPackageResolution", "ARCHS=arm64 x86_64",
        "ONLY_ACTIVE_ARCH=NO", "DEBUG_INFORMATION_FORMAT=dwarf",
        "CODE_SIGNING_ALLOWED=NO", "build",
    )

    with tempfile.TemporaryDirectory(dir=output) as temp:
        staging = Path(temp)
        app = staging / APP_NAME
        shutil.copytree(build / "Build/Products/Release" / APP_NAME, app, symlinks=True)
        binary = app / "Contents/MacOS/ClashGuardApp"
        run("/usr/bin/strip", "-S", "-x", str(binary))
        run("/usr/bin/lipo", str(binary), "-verify_arch", "arm64", "x86_64")
        for resource in RESOURCES:
            if (app / "Contents/Resources" / resource).read_bytes() != (ROOT / "ClashGuard" / resource).read_bytes():
                raise SystemExit(f"Packaged resource differs from source: {resource}")

        run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(app))
        run("/usr/bin/codesign", "--verify", "--strict", "--verbose=2", str(app))

        entries = [(ROOT / "LICENSE", "LICENSE")]
        for path in sorted(app.rglob("*")):
            if path.is_symlink():
                raise SystemExit(f"Unexpected symlink in application: {path.name}")
            if path.is_file():
                entries.append((path, path.relative_to(staging).as_posix()))
        archive = staging / ARCHIVE_NAME
        make_zip(archive, entries)

        # Use the macOS extractor to verify the archived permissions and signature.
        extracted = staging / "extracted"
        run("/usr/bin/ditto", "-x", "-k", str(archive), str(extracted))
        run("/usr/bin/codesign", "--verify", "--strict", "--verbose=2", str(extracted / APP_NAME))
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        checksum = staging / f"{ARCHIVE_NAME}.sha256"
        checksum.write_text(f"{digest}  {ARCHIVE_NAME}\n", encoding="ascii")
        archive.replace(output / archive.name)
        checksum.replace(output / checksum.name)
        print(f"{digest}  {output / ARCHIVE_NAME}")


if __name__ == "__main__":
    main()
