#!/usr/bin/env python3
"""Checks vehicle pads files (docs/pads.md): `<world>.pads.json`, found under directories or named."""

import argparse
import json
import math
import pathlib
import sys

CATEGORIES = ("", "land", "water", "air", "any")
TEXT = ("id", "vehicle", "team", "category")
NUMBERS = ("yaw", "respawn_sec", "abandon_sec", "min_players", "max_players")
FIELDS = TEXT + NUMBERS + ("pos", "enabled")


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def check(data, vehicles):
    """What is wrong with one file's parsed json."""
    if not isinstance(data, dict) or data.get("format") != "gs-vehicle-pads" or data.get("version") != 1:
        return ['not {"format": "gs-vehicle-pads", "version": 1}']
    pads = data.get("vehicle_pads")
    if not isinstance(pads, list):
        return ["vehicle_pads is not a list"]
    wrong = []
    seen = set()
    for i, pad in enumerate(pads):
        if not isinstance(pad, dict):
            wrong.append(f"pad {i}: not an object")
            continue
        name = f"pad {pad.get('id', i)}"
        wrong += [f"{name}: unknown field {k}" for k in pad if k not in FIELDS]
        wrong += [f"{name}: {k} is not text" for k in TEXT if k in pad and not isinstance(pad[k], str)]
        wrong += [f"{name}: {k} is not a number" for k in NUMBERS if k in pad and not number(pad[k])]
        wrong += [f"{name}: no {k}" for k in ("id", "vehicle") if not pad.get(k)]
        pos = pad.get("pos")
        if not (isinstance(pos, list) and len(pos) == 3 and all(number(n) for n in pos)):
            wrong.append(f"{name}: pos is not [x, y, z]")
        if "enabled" in pad and not isinstance(pad["enabled"], bool):
            wrong.append(f"{name}: enabled is not true or false")
        if str(pad.get("id")) in seen:
            wrong.append(f"{name}: id used twice")
        seen.add(str(pad.get("id")))
        for k in ("respawn_sec", "abandon_sec", "min_players", "max_players"):
            if number(pad.get(k)) and pad[k] < 0:
                wrong.append(f"{name}: {k} below 0")
        low, high = pad.get("min_players", 0), pad.get("max_players", 0)
        if number(low) and number(high) and 0 < high < low:
            wrong.append(f"{name}: max_players below min_players")
        if pad.get("category", "") not in CATEGORIES:
            wrong.append(f"{name}: category is none of {CATEGORIES}")
        if vehicles and pad.get("vehicle") and pad["vehicle"] != "random" and pad["vehicle"] not in vehicles:
            wrong.append(f"{name}: no vehicle {pad['vehicle']}")
    return wrong


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("paths", nargs="+", type=pathlib.Path)
    args.add_argument("--catalogue", action="append", default=[], type=pathlib.Path)
    opts = args.parse_args()
    vehicles = set()
    for path in opts.catalogue:
        vehicles |= {v["id"] for v in json.loads(path.read_text())["vehicles"]}
    files = []
    for path in opts.paths:
        files += sorted(path.rglob("*.pads.json")) if path.is_dir() else [path]
    bad = 0
    for path in files:
        try:
            wrong = check(json.loads(path.read_text()), vehicles)
        except (OSError, ValueError) as error:
            wrong = [str(error)]
        for line in wrong:
            print(f"{path}: {line}")
        bad += bool(wrong)
    print(f"check_pads: {len(files)} files, {bad} bad")
    return 1 if bad or not files else 0


if __name__ == "__main__":
    sys.exit(main())
