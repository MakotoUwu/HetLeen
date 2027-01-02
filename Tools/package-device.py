#!/usr/bin/env python3
"""Package an unsigned Release build for installation with personal signing. No credentials needed."""
import argparse
import plistlib
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("bundle", type=Path, help="Path to Release-iphoneos/HetLeen.app")
parser.add_argument("ipa", type=Path)
args = parser.parse_args()
app = args.bundle.resolve()
widget = app / "PlugIns/RideLive.appex"
framework = app / "Frameworks/MapLibre.framework"

def info(folder):
    with (folder / "Info.plist").open("rb") as f:
        data = plistlib.load(f)
    if data.get("DTPlatformName") != "iphoneos" or not (folder / data["CFBundleExecutable"]).is_file():
        raise ValueError(f"Expected an iPhone build at {folder}")
    return data

main = info(app)
extension = info(widget)
if extension["CFBundleIdentifier"] != main["CFBundleIdentifier"] + ".Live":
    raise ValueError("Widget identifier mismatch")
for key in ["CFBundleShortVersionString", "CFBundleVersion"]:
    if extension[key] != main[key]:
        raise ValueError(f"Widget and app disagree on {key}")
for file in [framework / "MapLibre",app / "Offline/HetLeen.gpx",app / "Offline/Eeklo.pmtiles",
             app / "Offline/Walk.gpx",app / "Maps/Gent.pmtiles",app / "Maps/Mechelen.pmtiles",
             app / "Offline/Places.json", app / "Offline/GuideIndex.json", app / "Offline/BuilderEeklo.bin",
             app / "Offline/BuilderGent.bin", app / "Offline/BuilderMechelen.bin"]:
    if not file.stat().st_size:
        raise ValueError(f"Empty resource at {file}")

# Fail before creating an archive if the build includes local paths or capture code.
for binary in [app / main["CFBundleExecutable"], widget / extension["CFBundleExecutable"]]:
    data = binary.read_bytes()
    if any(marker in data for marker in [b"/Users/", b"-FeatureReel", b"-ReviewSections", b"SimulatorReview"]):
        raise ValueError(f"Rebuild {binary.name} with Tools/build-ipa.sh to remove local paths and demo flags.")

with ZipFile(args.ipa, "w", ZIP_DEFLATED, compresslevel=5) as archive:
    for path in sorted(app.rglob("*")):
        if not path.is_file() or "_CodeSignature" in path.parts or path.name in {"embedded.mobileprovision", ".DS_Store"}:
            continue
        if path.is_symlink() or path.suffix.lower() in {
            ".mobileprovision", ".p8", ".p12", ".pem", ".key", ".sqlite", ".hetleen", ".xcuserstate"
        }:
            raise ValueError(f"Unexpected resource in app bundle: {path.name}")
        if path.suffix.lower() == ".gpx" and path.relative_to(app).as_posix() not in {
            "Offline/HetLeen.gpx", "Offline/Walk.gpx", "Offline/Spoorwegpad.gpx"
        }:
            raise ValueError("Only the guide tracks belong in the release")
        if path.suffix.lower() in {".jpg", ".jpeg"} and b"Exif\x00\x00" in path.read_bytes():
            raise ValueError(f"Photo contains EXIF metadata: {path.name}")
        archive.write(path,"Payload/"+str(path.relative_to(app.parent)))
with ZipFile(args.ipa) as archive:
    assert archive.testzip() is None
    for binary in [app/"HetLeen",widget/"RideLive",framework/"MapLibre"]:
        assert (archive.getinfo("Payload/"+str(binary.relative_to(app.parent))).external_attr >> 16) & 0o111
print(f"Verified {args.ipa.name} · {args.ipa.stat().st_size:,} bytes · unsigned")
