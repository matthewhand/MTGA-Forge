"""Select a reproducible offline Forge policy candidate from a frozen peer sample set."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys

SCHEMA = "forge-peer-policy-v1"
PROPERTY = b"HOLD_LAND_DROP_FOR_MAIN2_IF_UNUSED"


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()


def unique_fields(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("completion receipt contains a duplicate JSON field")
        result[key] = value
    return result


def read(path, limit):
    with path.open("rb") as handle:
        raw = handle.read(limit + 1)
    if len(raw) > limit:
        raise ValueError("input exceeds its supported size")
    return raw


def utc(value):
    result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.utcoffset() is None:
        raise ValueError("completion and freeze times need explicit offsets")
    return result.astimezone(timezone.utc)


def matches(graph, relation):
    return {
        tuple(pair)
        for edge in graph["edges"] if edge["type"] == relation
        for pair in edge["pairs"]
    }


def select(inputs, projection, attempts, stock):
    attempts = attempts.resolve(strict=True)
    if not attempts.is_dir():
        raise ValueError("expected an attempts directory")
    manifest = json.loads(inputs)
    if manifest["schema"] != SCHEMA or manifest["projectionSha256"] != digest(projection):
        raise ValueError("manifest schema or projection fingerprint differs")
    graph = json.loads(projection)
    if graph["schema"] != "forge-bot-styles-v1":
        raise ValueError("unsupported style projection")
    labels = graph["nodes"]
    bots = {x["id"] for x in labels["BotPersona"]}
    observer, peer = manifest["observer"], manifest["peer"]
    if observer == peer or observer not in bots or peer not in bots:
        raise ValueError("select two distinct known bot IDs")
    policy = labels["BotProfile"]
    if len(policy) != 1 or policy[0]["sha256"] != digest(stock):
        raise ValueError("stock AI bytes do not match the projection's policy")
    freeze = utc(manifest["freezeUtc"])
    seats = {x["id"]: x for x in labels["StyleSample"]}
    owned_by = matches(graph, "HAS_BASELINE")
    played_against = matches(graph, "OBSERVED_AGAINST")
    evidence = {}
    for choice in manifest["completions"]:
        sample_id = choice["sample"]
        if sample_id in evidence or (peer, sample_id) not in owned_by or (sample_id, observer) not in played_against:
            raise ValueError("duplicate or foreign peer sample")
        sample = seats[sample_id]
        attempt = sample["attempt"]
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,120}", attempt) or attempt == manifest["heldOutAttempt"]:
            raise ValueError("invalid or held-out attempt in evidence")
        source = (attempts / attempt / "result.json").resolve(strict=True)
        if source.parent != attempts / attempt:
            raise ValueError("attempt receipt escaped its source directory")
        receipt = read(source, 64 * 1024)
        result = json.loads(receipt, object_pairs_hook=unique_fields)
        if not isinstance(result, dict):
            raise ValueError("completion receipt must be a JSON object")
        if (digest(receipt) != choice["resultSha256"] or digest(canonical(result)) != sample["attemptHash"]
                or result["id"] != attempt or result["captureComplete"] is not True or result["resultValid"] is not True):
            raise ValueError("completion receipt differs from the frozen historical sample")
        if result["endedUtc"] != choice["endedUtc"] or utc(result["endedUtc"]) >= freeze:
            raise ValueError("sample was not completed before the evidence freeze")
        count = sample["offCasts"]
        if type(count) is not int or count < 0:
            raise ValueError("invalid off-turn cast count")
        evidence[sample_id] = {"sample":sample_id,"resultSha256":choice["resultSha256"],
                               "endedUtc":result["endedUtc"],"offTurnCasts":count}

    ordered = [evidence[key] for key in sorted(evidence)]
    total = sum(x["offTurnCasts"] for x in ordered)
    use_variant = len(ordered) >= 2 and total >= 2
    name = "LandMain1-v1" if use_variant else "Default"
    output = stock
    if use_variant:
        pattern = rb"(?m)^(" + PROPERTY + rb"=)100(\r?)$"
        output, count = re.subn(pattern, rb"\g<1>0\g<2>", stock)
        if count != 1:
            raise ValueError("stock profile does not contain the pinned hold-land setting once")
    return {
        "schema":SCHEMA, "scope":"offline positive-control experiment", "observer":observer,"peer":peer,
        "policy":name,"policySha256":digest(output),"stockPolicySha256":digest(stock),
        "projectionSha256":digest(projection),"manifestSha256":digest(inputs),
        "evidenceSha256":digest(canonical(ordered)), "completions":ordered,
        "sampleCount":len(ordered),"offTurnCasts":total,
    }, output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("projection", type=Path)
    parser.add_argument("attempts", type=Path)
    parser.add_argument("stock_profile", type=Path)
    parser.add_argument("--output-profile", type=Path)
    args = parser.parse_args()
    try:
        receipt, profile = select(read(args.manifest, 256 * 1024), read(args.projection, 16 * 1024 * 1024),
                                  args.attempts, read(args.stock_profile, 128 * 1024))
        if args.output_profile:
            with args.output_profile.open("xb") as handle:
                handle.write(profile)
        print(json.dumps(receipt, ensure_ascii=True))
        return 0
    except (AttributeError, KeyError, OSError, TypeError, ValueError) as error:
        print(f"Cannot plan peer policy: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
