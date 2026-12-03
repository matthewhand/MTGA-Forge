# Inspect a Forge action capture

Use Python 3 to verify or inspect a directory containing a completed
\`stock-forge-v1\` capture. It must contain \`result.json\`,
\`engine-events.jsonl\` and \`normalized.jsonl\`.

    python tools/replay-timeline.py verify path/to/capture
    python tools/replay-timeline.py show path/to/capture --step 6 --limit 12

The commands validate the receipt, source hashes and offsets, action sequence,
terminal outcome and starting seat before emitting JSON. The action timeline
reports recorded events only. Full board state and seat-visible information
would require a separate recording format.

The window can contain fewer actions at the end of a capture. A win includes
\`winnerSeat\` in its summary. A draw omits that field.
