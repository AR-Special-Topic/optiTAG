"""Verify and install the four local AG-4 FP16 Core ML packages for optiTAG."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil

root = Path(__file__).resolve().parents[2]
source_dir = root / "optiTAG/Recognition/PPFR"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("experiment", type=Path, help="AG-4 experiment root containing export/")
parser.add_argument("--check", action="store_true", help="Verify artifacts without installing")
args = parser.parse_args()
manifest = json.loads((source_dir / "PPFRModelAssets.json").read_bytes())
target = source_dir / "LocalModels"


def verify(package, specs):
    paths = {path.relative_to(package).as_posix() for path in package.rglob("*") if path.is_file()}
    expected_paths = {entry["rel_path"] for entry in specs["files"]}
    if paths != expected_paths:
        raise ValueError(f"Package constituent set differs: {package}")
    for entry in specs["files"]:
        path = package / entry["rel_path"]
        with path.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        if path.stat().st_size != entry["bytes"] or digest != entry["sha256"]:
            raise ValueError(f"Hash/size differs: {path}")


packages = []
for mode in ("00", "10", "01", "11"):
    specs = manifest["hashes"]["coreml_packages"][f"ir18_exp{mode}_fp16.mlpackage"]
    if specs["aggregate_sha256"] != manifest["models"][mode]["coreml_packages"]["fp16"]["aggregate_sha256"]:
        raise ValueError(f"Manifest mismatch: {mode}")
    source = args.experiment / specs["path"]
    destination = target / source.name
    verify(source, specs)
    if destination.exists():
        verify(destination, specs)
    packages.append((source, destination, specs))
if not args.check:
    target.mkdir(exist_ok=True)
    for source, destination, specs in packages:
        if not destination.exists():
            shutil.copytree(source, destination)
        verify(destination, specs)
print(f"Verified {len(packages)} FP16 Core ML packages" + ("" if args.check else f" in {target}"))
