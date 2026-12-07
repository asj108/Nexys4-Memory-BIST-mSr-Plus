#!/usr/bin/env python3
"""Checks the measured results in the testbench log.

The testbench prints one row per BIST run. This script verifies that:
  * Part 1:  every March algorithm passes on a fault-free SRAM, in exactly k*N + 2 cycles
  * Part 2:  March mSR+ passes with no fault and detects all 10 injected fault models
  * Part 3A: March mSR+ detects the dynamic faults CFdrd and CFwd that the
             classical algorithms (March A, March B, March C-, MATS++) miss
  * the simulation reached $finish

Part 3B (the coverage matrix) is reference data from the paper, so it isn't checked here.

Usage: python3 scripts/check_sim.py results/simulation.log
"""

import re
import sys

N = 256  # SRAM depth used by the testbench
ROW = re.compile(
    r"\|\s*(?P<label>.+?)\s*\|\s*Algo=(?P<algo>\d+)\s*\|\s*Fault=\s*(?P<fault>\d+)\s*\|"
    r"\s*Cycles=\s*(?P<cycles>\d+)\s*\(\s*(?P<k>\d+)N\)\s*\|\s*Errors=\s*(?P<errors>\d+)\s*\|"
    r".*PASS=(?P<pass_>[01]) FAIL=(?P<fail>[01])"
)
CLASSICAL = {0: "March A", 1: "March B", 2: "March C-", 3: "MATS++"}


def main(path: str) -> int:
    text = open(path, encoding="utf-8", errors="replace").read()
    sections = re.split(r"\n\s*PART ", text)
    part = {s.split(":", 1)[0].strip(): s for s in sections[1:]}
    rows = {name: [m.groupdict() for m in ROW.finditer(body)] for name, body in part.items()}
    errors: list[str] = []

    def expect(cond: bool, msg: str) -> None:
        print(("  ok   " if cond else "  FAIL ") + msg)
        if not cond:
            errors.append(msg)

    print("Part 1: all algorithms on a fault-free SRAM")
    p1 = rows.get("1", [])
    expect(len(p1) == 9, f"9 algorithms ran (found {len(p1)})")
    for r in p1:
        k, cyc = int(r["k"]), int(r["cycles"])
        expect(r["pass_"] == "1" and r["errors"] == "0" and cyc == k * N + 2,
               f"algo {r['algo']}: PASS with 0 errors in {cyc} cycles (expected {k}N+2 = {k * N + 2})")

    print("Part 2: March mSR+ with each injected fault model")
    p2 = {int(r["fault"]): r for r in rows.get("2", []) if r["algo"] == "8"}
    expect(sorted(p2) == list(range(11)), f"fault models 0..10 all ran (found {sorted(p2)})")
    if 0 in p2:
        expect(p2[0]["pass_"] == "1" and p2[0]["errors"] == "0", "no fault injected: PASS")
    for f in range(1, 11):
        if f in p2:
            expect(p2[f]["fail"] == "1" and int(p2[f]["errors"]) > 0,
                   f"fault model {f}: detected ({p2[f]['errors']} errors)")

    print("Part 3A: dynamic coupling faults CFdrd (4) and CFwd (9)")
    p3 = rows.get("3A", [])
    for fault, name in ((4, "CFdrd"), (9, "CFwd")):
        msrp = [r for r in p3 if r["fault"] == str(fault) and r["algo"] == "8"]
        expect(bool(msrp) and msrp[0]["fail"] == "1", f"March mSR+ detects {name}")
        for algo, algo_name in CLASSICAL.items():
            r = [x for x in p3 if x["fault"] == str(fault) and x["algo"] == str(algo)]
            expect(bool(r) and r[0]["pass_"] == "1", f"{algo_name} misses {name}")

    expect("$finish called" in text, "simulation reached $finish")

    print()
    if errors:
        print(f"{len(errors)} check(s) failed")
        return 1
    print("All measured results match expectations")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "results/simulation.log"))
