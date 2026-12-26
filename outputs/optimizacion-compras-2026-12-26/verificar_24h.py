"""Offline verifier for the four public, non-secret stability reports.

Pass the directory of ONE finished run. Defaults require the full 24 hours.
Use --short for a clearly marked local rehearsal under 90 seconds.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path


def verify(folder, short=False):
    data = {}
    hashes = {}
    for name in ("samples.jsonl", "cleanup.json", "summary.json", "progress.json"):
        raw = (folder / name).read_bytes()
        hashes[name] = hashlib.sha256(raw).hexdigest()
        data[name] = [json.loads(line) for line in raw.splitlines()] if name.endswith("jsonl") else json.loads(raw)
    rows = data["samples.jsonl"]
    final = data["summary.json"]
    cleanup = data["cleanup.json"]
    duration = final["requestedSeconds"]
    probe = final["probeSeconds"]
    cycle = final["purchaseSeconds"]
    n, k = math.ceil(duration / probe), math.ceil(duration / cycle)
    checks = [r for r in rows if r["event"] == "monitor"]
    orders = [r for r in rows if r["event"] == "purchase"]
    state = final["powerRequest"]
    sql = final["sql"]
    counters = final["functional"]
    problems = []

    def require(ok, description):
        if not ok:
            problems.append(description)

    require(30 <= duration <= 90 if short else (duration, probe, cycle) == (86400, 60, 300), "schedule")
    require(final == data["progress.json"] and final["phase"] == "elapsed"
            and final["success"] is True and final["elapsedSeconds"] >= duration, "completion")
    require(final["isolated"] and final["verifiedTLS"] and final["privateWorkspaceRemoved"], "isolation")
    require(cleanup["privateWorkspaceRemoved"] and all(cleanup[key] == "stopped" for key in
            ("api-0", "caddy", "jobs", "postgres", "redis")), "cleanup")
    require(state["verified"] and state["released"] and not state["active"]
            and state["sleepSeconds"] < 0.1, "power-request")
    require([row["active"] for row in rows if row["event"] == "powerRequest"] == [True, False], "power-events")
    require(not any(row["event"] in ("skipped", "httpFailure") for row in rows), "skips-or-http-failures")
    require(final["rounds"] == final["plannedRounds"] == n and final["plannedCycles"] == k
            and final["missingRounds"] == final["missingCycles"] == 0, "slots")
    require([r["slot"] for r in checks] == list(range(1, n + 1)), "monitor-sequence")
    require([r["slot"] for r in orders] == list(range(1, k + 1)), "purchase-sequence")
    targets = {"readiness", "students", "kitchen", "administration"}
    require(all(set(row["results"]) == targets and all(p["http"] == 200 and p["reason"] is None
                and p["latencyMs"] < final["slowMs"] for p in row["results"].values())
                for row in checks), "portal-samples")
    require(all(final["monitor"][t]["samples"] == n and final["monitor"][t]["alerts"] == 0 for t in targets),
            "portal-totals")
    require(all(r["passed"] for r in orders) and counters.get("failed", 0) == 0
            and all(counters.get(key) == k for key in ("created", "seenByKitchen", "cancelled", "stockRestored", "passed"))
            and counters.get("rotatedCredentials") == 2 * k, "functional")
    require(sql["orders"] == sql["restored"] == sql["distinctReceipts"] == k
            and sql["deadlocks"] == sql["inventoryMismatches"] == 0, "sql")
    return {
        "success": not problems, "rehearsal": short, "seconds": duration,
        "rounds": len(checks), "purchases": len(orders),
        "failures": problems, "sha256": hashes,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--short", action="store_true")
    args = parser.parse_args()
    try:
        result = verify(args.folder, args.short)
    except (OSError, ValueError, KeyError, TypeError, ZeroDivisionError, OverflowError) as exc:
        result = {"success": False, "unavailableOrInvalid": type(exc).__name__}
    print(json.dumps(result, allow_nan=False))
    raise SystemExit(0 if result["success"] else 1)
