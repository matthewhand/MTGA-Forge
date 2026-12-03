"""Verify or step through the observed actions in one Forge stock-bot capture."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

SCHEMA = "stock-forge-v1"
CAPTURE = "typed-game-events-v1"
ACTIONS = {"turn", "phase", "land", "cast"}
FIELDS = ("seq", "type", "seat", "turn", "phase", "card",
          "sourceLine", "sourceByte", "sourceSha256")
MAX_CAPTURE = 64 * 1024 * 1024


def read_bounded(folder, name, limit):
    path = folder / name
    if path.is_symlink() or path.resolve().parent != folder:
        raise ValueError(f"{name}: expected a file inside the capture directory")
    with path.open("rb") as source:
        data = source.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"{name}: file exceeds the supported size")
    return data


def source_file(folder, name, artifacts):
    expected = artifacts[name]
    size = expected["bytes"]
    if type(size) is not int or not 0 < size <= MAX_CAPTURE:
        raise ValueError(f"{name}: invalid declared file size")
    data = read_bounded(folder, name, size)
    if len(data) != size or hashlib.sha256(data).hexdigest() != expected["sha256"]:
        raise ValueError(f"{name}: byte count or SHA-256 does not match the capture receipt")
    return data


def json_object(data, label):
    value = json.loads(data)
    if not isinstance(value, dict):
        raise ValueError(f"{label}: expected a JSON object")
    return value


def verify(folder):
    folder = folder.resolve(strict=True)
    result = json_object(read_bounded(folder, "result.json", 64 * 1024), "result.json")
    if (result.get("schema"), result.get("capture")) != (SCHEMA, CAPTURE):
        raise ValueError("unsupported capture format; expected stock-forge-v1 typed game events")
    if result.get("captureComplete") is not True or result.get("resultValid") is not True:
        raise ValueError("capture is incomplete or has no valid terminal result")

    if (result.get("reason") != "normal" or result.get("engineResult") not in ("win", "draw")
            or type(result.get("startingSeat")) is not int or result["startingSeat"] not in (1, 2)
            or (result["engineResult"] == "win" and
                (type(result.get("winnerSeat")) is not int or result["winnerSeat"] not in (1, 2)))):
        raise ValueError("invalid terminal result")

    raw_name = "engine-events.jsonl"
    raw = source_file(folder, raw_name, result["artifacts"]).splitlines(keepends=True)
    captured = source_file(folder, "normalized.jsonl", result["artifacts"]).splitlines()
    if (type(result.get("eventCount")) is not int or len(captured) != result["eventCount"]
            or len(raw) != len(captured) + 1):
        raise ValueError("sequence length does not match the capture receipt")
    if not captured:
        raise ValueError("capture contains no observed events")

    source_hash = result["artifacts"][raw_name]["sha256"]
    identity = result["id"]
    offset = 0
    events = []
    for seq, (raw_line, normalized) in enumerate(zip(raw, captured), start=1):
        action = json_object(raw_line, f"raw event {seq}")
        if type(action.get("seq")) is not int or action["seq"] != seq or action["type"] not in ACTIONS:
            raise ValueError(f"event {seq}: invalid sequence or event type")
        expected = dict(action, id=f"{identity}-event-{seq:05d}", attempt=identity,
                        sourceLine=seq, sourceByte=offset, sourceSha256=source_hash)
        if json_object(normalized, f"normalized event {seq}") != expected:
            raise ValueError(f"event {seq}: normalized data does not match the raw event")
        events.append({key: expected[key] for key in FIELDS if key in expected})
        offset += len(raw_line)

    final = json_object(raw[-1], "terminal event")
    if (final.get("type") != "result" or final.get("seq") != len(raw)
            or any(final.get(key) != result.get(key) for key in ("reason", "startingSeat", "winnerSeat"))
            or final.get("result") != result.get("engineResult")):
        raise ValueError("terminal event does not match the capture receipt")
    first = next((e.get("seat") for e in events if e["type"] == "turn" and e.get("turn") == 1), None)
    if first != final["startingSeat"]:
        raise ValueError("first observed turn does not match the terminal starting seat")
    summary = {"attempt": identity, "capture": CAPTURE, "view": "timeline",
               "events": len(events), "sourceSha256": source_hash,
               "result": final["result"], "startingSeat": final["startingSeat"]}
    if final["result"] == "win":
        summary["winnerSeat"] = final["winnerSeat"]
    return summary, events


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("verify", help="check hashes, event sequence, and terminal result")
    show = commands.add_parser("show", help="show a window of the verified offline timeline")
    for command in (check, show):
        command.add_argument("attempt_directory", type=Path)
    show.add_argument("--step", type=int, default=1, help="first sequence to show (one-based)")
    show.add_argument("--limit", type=int, default=20, help="number of actions to show (1-100)")
    args = parser.parse_args()
    if args.command == "show" and (args.step < 1 or not 1 <= args.limit <= 100):
        show.error("step must be positive and limit must be between 1 and 100")
    try:
        info, events = verify(args.attempt_directory)
        if args.command == "show":
            if args.step > len(events):
                show.error("step must be in the capture")
            info["actions"] = events[args.step - 1:args.step - 1 + args.limit]
        print(json.dumps(info, ensure_ascii=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(f"Replay capture could not be verified: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
