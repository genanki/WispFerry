# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""Build an ad-hoc signed Community launcher. Never read an installed app."""
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
from struct import pack
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
BUILD = ROOT / ".build"
APP = "WispFerry Community"
IDENTIFIER = "org.wispferry.community"
EXECUTABLE = "WispFerry"


def run(*args):
    subprocess.run(args, check=True, stdin=subprocess.DEVNULL)


def finder_view():
    # A minimal Finder record with fixed positions and no personal metadata.
    # DS_Store format https://metacpan.org/dist/Mac-Finder-DSStore/view/DSStoreFormat.pod
    rows = []

    def entry(name, kind, value, tag=b"blob"):
        if tag == b"blob":
            value = pack(">I", len(value)) + value
        rows.append(pack(">I", len(name)) + name.encode("utf-16be") + kind + tag + value)

    window = dict(WindowBounds="{{200, 160}, {568, 256}}", ShowToolbar=False,
                  ShowSidebar=False, ShowStatusBar=False, ShowPathbar=False, ShowTabView=False)
    icons = dict(viewOptionsVersion=1, arrangeBy="none", gridSpacing=110.0, textSize=13.0,
                 iconSize=92.0, labelOnBottom=True, backgroundType=0, showIconPreview=True)
    entry(".", b"bwsp", plistlib.dumps(window, fmt=plistlib.FMT_BINARY))
    entry(".", b"icvp", plistlib.dumps(icons, fmt=plistlib.FMT_BINARY))
    entry(".", b"vSrn", pack(">I", 1), b"long")
    entry(".", b"vstl", b"icnv", b"type")
    for name, x in [("Applications", 426), (APP + ".app", 142)]:
        entry(name, b"Iloc", pack(">II", x, 104) + b"\xff" * 6 + b"\0\0")

    header = pack(">I4sIII16x", 1, b"Bud1", 2048, 2048, 2048)
    tree = pack(">5I", 2, 0, len(rows), 1, 4096)
    directory = pack(">5I", 3, 0, 2048 | 11, 32 | 5, 4096 | 12).ljust(1032, b"\0")
    directory += pack(">IB4sI", 1, 4, b"DSDB", 1)
    for bit in range(32):
        free = 6 <= bit <= 10 or bit >= 13
        directory += pack(">II", 1, 1 << bit) if free else pack(">I", 0)
    leaf = pack(">II", 0, len(rows)) + b"".join(rows)
    return (header.ljust(36, b"\0") + tree).ljust(2052, b"\0") + directory.ljust(2048, b"\0") + leaf.ljust(4096, b"\0")


def copy_input(source, dest, mode=0o644):
    if source.resolve(strict=True) != source or not source.is_file():
        raise ValueError(f"Expected a regular input at {source.name}")
    shutil.copyfile(source, dest)
    dest.chmod(mode)
    content = dest.read_bytes()
    if not content or any(os.fsencode(p) + b"/" in content for p in [Path.home(), ROOT]):
        raise ValueError(f"Empty input or local build path in {source.name}")


def assemble(work, app):
    contents = app / "Contents"
    resources = contents / "Resources"
    binary = contents / "MacOS" / EXECUTABLE
    resources.mkdir(parents=True)
    binary.parent.mkdir()
    copy_input(HERE / "Info.plist", contents / "Info.plist")
    copy_input(BUILD / EXECUTABLE, binary, 0o755)
    copy_input(ROOT / "Resources/Steam.sb", resources / "Steam.sb")
    for name in ["LICENSE", "NOTICE"]:
        copy_input(ROOT / name, resources / name)
    run("/usr/bin/lipo", binary, "-verify_arch", "arm64")
    # Only strip and sign the disposable copy. Leave make build's output intact.
    run("/usr/bin/codesign", "--remove-signature", binary)
    run("/usr/bin/strip", "-x", binary)
    iconset = work / "WispFerry.iconset"
    iconset.mkdir()
    run("/usr/bin/xcrun", "swift", "-module-cache-path", BUILD / "modules",
        HERE / "Icon.swift", iconset)
    run("/usr/bin/iconutil", "-c", "icns", iconset, "-o", resources / "WispFerry.icns")
    run("/usr/bin/codesign", "--sign", "-", "--timestamp=none", app)
    run("/usr/bin/codesign", "--verify", "--strict", f'-R=identifier "{IDENTIFIER}"', app)


def publish(work, outputs):
    # Do not replace arbitrary files, launchers or linked output paths.
    for item in outputs:
        previous = BUILD / item.name
        if previous.is_symlink():
            raise ValueError(f"Refusing symlink {item.name}")
        if not previous.exists():
            continue
        if item.is_dir():
            info = previous / "Contents/Info.plist"
            if info.resolve(strict=True) != info or plistlib.loads(info.read_bytes()).get("CFBundleIdentifier") != IDENTIFIER:
                raise ValueError("Output belongs to a different application")
        elif not previous.is_file():
            raise ValueError(f"Unexpected output type for {item.name}")

    backup = work / "previous"
    backup.mkdir()
    moved = []
    try:
        for item in outputs:
            target = BUILD / item.name
            if target.exists():
                target.rename(backup / item.name)
            moved.append((item, target))
            item.rename(target)
    except BaseException:
        for item, target in reversed(moved):
            if target.exists():
                target.rename(item)
            old = backup / item.name
            if old.exists():
                old.rename(target)
        raise


def main():
    if not BUILD.is_dir() or BUILD.is_symlink() or not (BUILD / EXECUTABLE).is_file():
        raise ValueError("Run make build first in this repository")
    info = plistlib.loads((HERE / "Info.plist").read_bytes())
    if (info["CFBundleIdentifier"], info["CFBundleName"], info["CFBundleExecutable"]) != (IDENTIFIER, APP, EXECUTABLE):
        raise ValueError("Unexpected Community app metadata")
    version = info["CFBundleShortVersionString"]
    if len(version.split(".")) != 3 or not all(x.isdecimal() for x in version.split(".")):
        raise ValueError("Expected a three-part numeric version")
    with tempfile.TemporaryDirectory(dir=BUILD, prefix=".community-") as folder:
        work = Path(folder)
        volume = work / "Install"
        volume.mkdir()
        app = volume / (APP + ".app")
        assemble(work, app)
        (volume / "Applications").symlink_to("/Applications")
        (volume / ".DS_Store").write_bytes(finder_view())
        image = work / f"WispFerry-Community-{version}-arm64.dmg"
        run("/usr/bin/hdiutil", "create", "-quiet", "-nospotlight", "-format", "ULMO",
            "-fs", "HFS+", "-volname", APP, "-srcfolder", volume, image)
        run("/usr/bin/hdiutil", "verify", "-quiet", image)
        digest = hashlib.sha256(image.read_bytes()).hexdigest()
        sidecar = image.with_suffix(".dmg.sha256")
        sidecar.write_text(f"{digest}  {image.name}\n", encoding="ascii")
        publish(work, [app, image, sidecar])
        print(f".build/{image.name}  SHA-256 {digest}")


if __name__ == "__main__":
    try:
        if BUILD.is_symlink() or not BUILD.is_dir():
            raise ValueError("Run make build first in this repository")
        fd = os.open(BUILD, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            main()
        finally:
            os.close(fd)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Packaging failed. {error}")
