#!/usr/bin/env python3
"""Package an unsigned Release build for personal re-signing. No credentials needed."""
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
if info(widget)["CFBundleIdentifier"] != main["CFBundleIdentifier"] + ".Live":
    raise ValueError("Widget identifier mismatch")
for file in [framework / "MapLibre",app / "Offline/HetLeen.gpx",app / "Offline/Eeklo.pmtiles",
             app / "Offline/Walk.gpx",app / "Maps/Gent.pmtiles",app / "Maps/Mechelen.pmtiles"]:
    if not file.stat().st_size:
        raise ValueError(f"Empty resource at {file}")

with ZipFile(args.ipa, "w", ZIP_DEFLATED, compresslevel=5) as archive:
    for path in sorted(app.rglob("*")):
        if not path.is_file() or "_CodeSignature" in path.parts or path.name == "embedded.mobileprovision":
            continue
        archive.write(path,"Payload/"+str(path.relative_to(app.parent)))
with ZipFile(args.ipa) as archive:
    assert archive.testzip() is None
    for binary in [app/"HetLeen",widget/"RideLive",framework/"MapLibre"]:
        assert (archive.getinfo("Payload/"+str(binary.relative_to(app.parent))).external_attr >> 16) & 0o111
print(f"Verified {args.ipa.name} · {args.ipa.stat().st_size:,} bytes · unsigned")
