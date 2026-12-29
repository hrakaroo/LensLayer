#!/usr/bin/env python3
"""Build locally, then explicitly export and notarize a tagged LensLayer release."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
VERSION, BUILD = "1.2.0", "14"
NAME = f"LensLayer-{VERSION}"
OUT = ROOT / ".build" / "release" / VERSION
ARCHIVE = OUT / "LensLayer.xcarchive"
LOCAL = OUT / "local"
DIST = OUT / "dist"
SOURCE = DIST / f"{NAME}-source.zip"
DMG = LOCAL / f"{NAME}.dmg"


def run(*args, **kwargs):
    subprocess.run(args, check=True, cwd=ROOT, **kwargs)


def output(*args, **kwargs):
    return subprocess.check_output(args, cwd=ROOT, **kwargs).decode().strip()


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def checksums(*files):
    (DIST / "SHA256SUMS").write_text("".join(f"{digest(f)}  {f.name}\n" for f in files))


def verify_app(app, team, public=False):
    run("codesign", "--verify", "--strict", "--deep", app)
    extensions = list((app / "Contents/Library/SystemExtensions").glob("*.systemextension"))
    require(len(extensions) == 1, "Expected exactly one camera extension")
    for bundle in (app, extensions[0]):
        contents = bundle / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        require((info["CFBundleShortVersionString"], info["CFBundleVersion"]) == (VERSION, BUILD),
                f"Check the version and build number in {bundle.name}")
        archs = output("lipo", "-archs", contents / "MacOS" / info["CFBundleExecutable"]).split()
        require(set(archs) == {"arm64", "x86_64"}, f"Expected a universal binary in {bundle.name}")
        run("codesign", "--verify", "--strict", bundle)
        signature = output("codesign", "-dvv", bundle, stderr=subprocess.STDOUT)
        require(f"TeamIdentifier={team}" in signature and "(runtime)" in signature,
                f"Check Hardened Runtime and team for {bundle.name}")
        if public:
            require("Authority=Developer ID Application:" in signature and "Timestamp=" in signature,
                    f"Missing Developer ID signature or secure timestamp on {bundle.name}")
        ent = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", "-", "--xml", bundle], stderr=subprocess.DEVNULL))
        expected = ROOT / ("App/LensLayer.entitlements" if bundle == app else "Camera/Camera.entitlements")
        for key, value in plistlib.loads(expected.read_bytes()).items():
            require(ent.get(key) == value, f"Check entitlement {key} on {bundle.name}")
        require(not ent.get("com.apple.security.get-task-allow"), "Debug entitlement present")
    for filename in ("LICENSE", "THIRD_PARTY_LICENSE.txt"):
        require((app / "Contents/Resources" / filename).read_bytes() == (ROOT / filename).read_bytes(),
                f"Check bundled {filename}")


def make_image(app, dest):
    with tempfile.TemporaryDirectory(dir=LOCAL) as folder:
        # The folder mode becomes the disk image root. Keep the outer staging area private.
        stage = Path(folder) / "LensLayer"
        stage.mkdir()
        stage.chmod(0o755)
        run("ditto", app, stage / "LensLayer.app")
        (stage / "Applications").symlink_to("/Applications")
        # Fall back to hdiutil on systems without diskutil image creation.
        modern = subprocess.run(["diskutil", "image", "create", "from", "--help"],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if modern.returncode == 0:
            run("diskutil", "image", "create", "from", "--volumeName", "LensLayer",
                "--format", "UDZO", stage, dest)
        else:
            run("hdiutil", "create", "-volname", "LensLayer", "-format", "UDZO",
                "-srcfolder", stage, dest)
    run("hdiutil", "verify", dest)


def prepare(tree):
    require(not OUT.exists(), f"Move the previous release directory aside first: {OUT}")
    LOCAL.mkdir(mode=0o700, parents=True)
    DIST.mkdir()
    run("git", "archive", "--format=zip", f"--prefix={NAME}/", "-o", SOURCE, tree)
    with tempfile.TemporaryDirectory(dir=LOCAL) as folder:
        run("ditto", "-x", "-k", SOURCE, folder)
        src = Path(folder) / NAME
        run(src / "test.sh")
        run("xcodebuild", "-quiet", "-project", src / "LensLayer.xcodeproj", "-scheme", "LensLayer",
            "-configuration", "Release", "-destination", "generic/platform=macOS",
            "-derivedDataPath", LOCAL / "DerivedData", "-archivePath", ARCHIVE,
            "ARCHS=arm64 x86_64", "ONLY_ACTIVE_ARCH=NO", "archive")
        shutil.copyfile(src / "docs/releases" / f"v{VERSION}.md", OUT / "release-notes.md")
    app = ARCHIVE / "Products/Applications/LensLayer.app"
    verify_app(app, archive_team())
    make_image(app, LOCAL / f"{NAME}-LOCAL-ONLY.dmg")
    checksums(SOURCE)
    (LOCAL / "prepared").write_text(f"{tree} {digest(SOURCE)}")
    print(f"Verified {NAME} from the source ZIP. Keep the archive and local disk image private.")


def archive_team():
    return plistlib.loads((ARCHIVE / "Info.plist").read_bytes())["ApplicationProperties"]["Team"]


def package(team, provision):
    identities = output("security", "find-identity", "-v", "-p", "codesigning")
    matches = re.findall(r'([0-9A-Fa-f]{40}) "Developer ID Application: [^"]+ \(' + re.escape(team) + r'\)"',
                         identities)
    require(matches, f"Install a Developer ID Application identity for team {team} in Keychain.")
    require(not any(f.exists() for f in (DMG, LOCAL / "notary.json", DIST / DMG.name)),
            "An image or notarization record already exists. Review it before exporting again.")
    options = LOCAL / "ExportOptions.plist"
    options.write_bytes(plistlib.dumps(dict(method="developer-id", destination="export",
                                           signingStyle="automatic", teamID=team)))
    with tempfile.TemporaryDirectory(dir=LOCAL) as folder:
        export = Path(folder) / "export"
        run("xcodebuild", "-exportArchive", "-archivePath", ARCHIVE, "-exportPath", export,
            "-exportOptionsPlist", options, *(["-allowProvisioningUpdates"] if provision else []))
        app = export / "LensLayer.app"
        verify_app(app, team, public=True)
        image = Path(folder) / DMG.name
        make_image(app, image)
        run("codesign", "--sign", matches[0], "--timestamp", image)
        run("codesign", "--verify", "--strict", image)
        image.rename(DMG)
    (LOCAL / "signed").write_text(digest(DMG))
    print(f"Signed {DMG}. Notarization is still required.")


def notarize(profile):
    require(DMG.is_file() and (LOCAL / "signed").read_text() == digest(DMG),
            "Run package first and keep the signed image unchanged.")
    run("codesign", "--verify", "--strict", DMG)
    receipt = LOCAL / "notary.json"
    if not receipt.exists():
        result = output("xcrun", "notarytool", "submit", DMG, "--keychain-profile", profile,
                        "--wait", "--output-format", "json")
        receipt.write_text(result)
    response = json.loads(receipt.read_text())
    require(response.get("status") == "Accepted", f"Check Apple's submission {response.get('id')}: {receipt}")
    with tempfile.TemporaryDirectory(dir=LOCAL) as folder:
        image = Path(folder) / DMG.name
        shutil.copyfile(DMG, image)
        run("xcrun", "stapler", "staple", image)
        run("xcrun", "stapler", "validate", image)
        run("codesign", "--verify", "--strict", image)
        run("spctl", "-a", "-t", "open", "--context", "context:primary-signature", "-v", image)
        image.rename(DIST / DMG.name)
    checksums(SOURCE, DIST / DMG.name)
    print(f"Release assets in {DIST}. Test installation before publishing.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("prepare", help="test and archive staged source without uploading")
    commands.add_parser("package", help="export and sign a Developer ID disk image").add_argument(
        "--provision", action="store_true", help="allow Xcode to update Apple signing resources")
    commands.add_parser("notarize", help="submit the signed disk image to Apple").add_argument("profile")
    args = parser.parse_args()
    require(not output("git", "diff", "--name-only"), "Stage or set aside pending changes first.")
    require(not output("git", "ls-files", "--others", "--exclude-standard"), "Check untracked files first.")
    tree = output("git", "write-tree")
    if args.action == "prepare":
        prepare(tree)
    else:
        tag = f"v{VERSION}"
        require(output("git", "rev-parse", f"{tag}^{{commit}}") == output("git", "rev-parse", "HEAD")
                and output("git", "rev-parse", "HEAD^{tree}") == tree, f"Check out the clean {tag} tag.")
        prepared = LOCAL / "prepared"
        require(prepared.is_file() and SOURCE.is_file() and prepared.read_text() == f"{tree} {digest(SOURCE)}",
                "Run prepare on this tag first.")
        if args.action == "package":
            package(archive_team(), args.provision)
        else:
            notarize(args.profile)
