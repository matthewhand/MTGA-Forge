# Offline peer policy planner

The stock Forge bot graph can supply a bounded policy experiment.
Run python tools/plan-peer-policy.py with four paths in order: the experiment
manifest, the style projection JSON, the retained attempts directory, and
the exact bundled Default.ai. The optional output-profile path creates a new
file and refuses to overwrite a profile.

Use schema forge-peer-policy-v1. Record observer and peer persona IDs,
projectionSha256, an offset-aware freezeUtc, a heldOutAttempt to exclude, and
a completions array. Each completion has sample, resultSha256, and endedUtc.
Freeze these inputs before the held-out run. The tool verifies the receipt
against the graph, the exact peer pairing and the actual completion time.
The manifest stores each receipt's byte hash. The graph stores the canonical
JSON hash. Receipt objects must contain unique field names.

The positive-control rule is intentionally simple. At least two verified
samples and two observed off-turn casts select LandMain1-v1. It alters only
the stock hold-land probability, from 100 to 0. Less qualifying evidence
returns Default. The output ties both profiles and the evidence to hashes.

A retained two-game history produced the variant deterministically.
Tests also rejected late, unrelated, held-out and altered receipts.
The graph represents offline diagnostic evidence. This planner produces
a candidate profile. An isolated engine decision test still has to load it,
offer the same legal choices to both profiles, and measure a behavioral
difference before it can support a learning claim.
