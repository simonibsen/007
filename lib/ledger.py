#!/usr/bin/env python3
"""Read 007's outcome ledger (#5): one JSON line per handoff M processed, in
$SANDBOX_HOME/<repo>/ledger.jsonl. M is its only writer; this only reads it.

  ledger.py summary <ledger> [--merged]   recent runs and totals, per model
  ledger.py similar <ledger> <brief-file>  past runs cut off on a similar brief

--merged asks gh for the state of each shipped PR, so it needs gh and network.
Standard library only: the host may have no third-party packages.
"""
import json
import re
import statistics
import subprocess
import sys


def load(path):
    rows = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    continue  # a torn or hand-edited line must not hide the rest
    except FileNotFoundError:
        pass
    return rows


def minutes(sec):
    return "" if sec is None else f"{sec / 60:.0f}m"


def cost(row):
    c = (row.get("usage") or {}).get("total_cost_usd")
    return c if isinstance(c, (int, float)) else None


def model(row):
    m = (row.get("usage") or {}).get("models") or []
    return ",".join(m) if m else "?"


def pr_state(url):
    try:
        out = subprocess.run(["gh", "pr", "view", url, "--json", "state", "-q", ".state"],
                             capture_output=True, text=True, timeout=30)
        return out.stdout.strip() or "?"
    except Exception:
        return "?"


def summary(path, merged=False, last=15):
    rows = load(path)
    if not rows:
        print(f"no runs recorded yet ({path})")
        return
    print(f"== last {min(last, len(rows))} of {len(rows)} runs ==")
    print(f"{'when':<17} {'task':<18} {'outcome':<14} {'gate':<5} {'revert':<13} {'agent':>6} {'gate':>5} {'cost':>7}  model")
    for r in rows[-last:]:
        c = cost(r)
        print(f"{r.get('ts', '')[:16]:<17} {r.get('task', '')[:18]:<18} {r.get('outcome', '')[:14]:<14} "
              f"{'pass' if r.get('tests_passed') else 'FAIL':<5} "
              f"{(r.get('revert_check') or {}).get('result', '')[:13]:<13} "
              f"{minutes(r.get('agent_seconds')):>6} {minutes(r.get('gate_seconds')):>5} "
              f"{'' if c is None else f'${c:.2f}':>7}  {model(r)}")

    shipped = [r for r in rows if r.get("outcome") == "shipped"]
    cut = [r for r in rows if r.get("cut_by")]
    costs = [c for c in map(cost, rows) if c is not None]
    agent = [r["agent_seconds"] for r in rows if isinstance(r.get("agent_seconds"), int)]
    gate = [r["gate_seconds"] for r in rows if isinstance(r.get("gate_seconds"), int)]
    print("\n== totals ==")
    print(f"runs {len(rows)} · shipped {len(shipped)} · cut off by a cap {len(cut)}"
          + (f" · total cost ${sum(costs):.2f}" if costs else ""))
    if agent:
        print(f"agent time: median {minutes(statistics.median(agent))}, max {minutes(max(agent))}")
    if gate:
        print(f"gate time:  median {minutes(statistics.median(gate))}, max {minutes(max(gate))}")
    if merged and shipped:
        states = [pr_state(r["pr"]) for r in shipped if r.get("pr")]
        print(f"shipped PRs: {states.count('MERGED')} merged, {states.count('OPEN')} open, "
              f"{states.count('CLOSED')} closed (of {len(states)} with a recorded PR)")

    by_model = {}
    for r in rows:
        by_model.setdefault(model(r), []).append(r)
    if len(by_model) > 1 or "?" not in by_model:
        print("\n== by model ==")
        for m, rs in sorted(by_model.items()):
            cs = [c for c in map(cost, rs) if c is not None]
            turns = [(r.get("usage") or {}).get("num_turns") for r in rs]
            turns = [t for t in turns if isinstance(t, int)]
            ship = sum(1 for r in rs if r.get("outcome") == "shipped")
            print(f"{m}: {len(rs)} runs, shipped {ship}"
                  + (f", mean cost ${statistics.mean(cs):.2f}" if cs else "")
                  + (f", mean turns {statistics.mean(turns):.0f}" if turns else "")
                  + f", cut off {sum(1 for r in rs if r.get('cut_by'))}")


WORD = re.compile(r"[a-z0-9_]{3,}")


def words(text):
    return set(WORD.findall((text or "").lower()))


def similar(path, brief_file, threshold=0.5):
    """Past runs cut off by a cap whose brief shares at least `threshold` of its words
    (Jaccard) with this one. A heuristic warning, not a prediction: it catches a re-run
    of a brief that already timed out, and little else."""
    try:
        brief = words(open(brief_file, encoding="utf-8").read())
    except OSError:
        return
    if not brief:
        return
    for r in load(path):
        if not r.get("cut_by"):
            continue
        past = words(r.get("brief"))
        if not past:
            continue
        j = len(brief & past) / len(brief | past)
        if j >= threshold:
            print(f"{r.get('task', '?')} ({r.get('ts', '')[:10]}): cut off by {r['cut_by']} "
                  f"after {minutes(r.get('agent_seconds'))}, brief {j:.0%} similar")


if __name__ == "__main__":
    a = sys.argv[1:]
    if len(a) >= 2 and a[0] == "summary":
        summary(a[1], merged="--merged" in a[2:])
    elif len(a) == 3 and a[0] == "similar":
        similar(a[1], a[2])
    else:
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
