"""Checks the logger's garage sync against Dragon Drive's ecosystem contract (syntaxless/dragon-drive, contract/).

    python tools/check_contract.py /path/to/dragon-drive

Fails when the Dragon Drive keys in Core/Sources/DynoLoggerCore/GarageSync.swift (dragonDriveKeys and the mapping in
dragonDrive(_:)) differ from contract/fields.json, when a field maps to a VehicleProfile property other than the
contract's, or when a unit constant differs. The Core test ContractTests round-trips the sample garage.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SYNC = ROOT / "Core/Sources/DynoLoggerCore/GarageSync.swift"
PROFILE = ROOT / "Core/Sources/DynoLoggerCore/VehicleProfile.swift"


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    path = pathlib.Path(sys.argv[1]) / "contract/fields.json"
    if not path.exists():
        print("::warning title=No contract::Dragon Drive has no contract/fields.json on this branch yet; skipped.")
        return 0
    contract = json.loads(path.read_text())
    fields = contract["fields"]
    sync = SYNC.read_text()
    profile = PROFILE.read_text()
    errors = []

    m = re.search(r"dragonDriveKeys = \[([^\]]*)\]", sync)
    keys = re.findall(r'"(\w+)"', m.group(1)) if m else []
    if sorted(keys) != sorted(f["key"] for f in fields):
        errors.append(f"GarageSync.dragonDriveKeys {sorted(keys)} differ from the contract's {sorted(f['key'] for f in fields)}")

    mapping = dict(re.findall(r'd\["(\w+)"\] = p\.(\w+)', sync))
    props = set(re.findall(r"public var (\w+): Double\?", profile))
    for f in fields:
        if mapping.get(f["key"]) != f["logger"]:
            errors.append(f"dragonDrive(_:) writes {f['key']} from {mapping.get(f['key'])}, the contract says {f['logger']}")
        if f["logger"] not in props:
            errors.append(f"VehicleProfile has no {f['logger']}")

    c = contract["conversions"]
    if f"1 / {c['kgPerLb']}" not in sync:
        errors.append(f"GarageSync.lbPerKg is not 1 / {c['kgPerLb']}")
    if f"litresPerGallon = {c['litresPerUSGallon']}" not in sync:
        errors.append(f"GarageSync.litresPerGallon is not {c['litresPerUSGallon']}")

    for e in errors:
        print(f"::error::{e}")
    if not errors:
        print(f"Garage sync matches the contract's {len(fields)} fields and units.")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
