"""
compare_pe_vs_golden.py
------------------------
Phase 3, sub-stage 3.13: Compare RTL against Python.

Reads pe_random_trace.csv (produced by tb_pe_random.sv running under
Icarus Verilog -- i.e. REAL RTL simulation output, not hand-computed
values), independently recomputes the expected running-accumulator value
in plain Python for every single (trial, term) row, and reports any
mismatch.

This is the automated, scalable version of the manual comparison done in
tb_pe.sv (3.12) -- 500 trials x 8 terms = 4000 independent MAC results
checked, rather than a handful of hand-picked cases.
"""

import csv
import sys
from collections import defaultdict


def main(csv_path: str = "pe_random_trace.csv"):
    trials = defaultdict(list)  # trial_id -> list of (term_idx, a, b, acc_after)

    with open(csv_path, newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            trials[int(row["trial"])].append((
                int(row["term_idx"]), int(row["a"]), int(row["b"]), int(row["acc_after"])
            ))

    total_checks = 0
    total_failures = 0

    for trial_id, rows in trials.items():
        rows.sort(key=lambda r: r[0])  # ensure term order
        running_acc = 0
        for term_idx, a, b, acc_after_rtl in rows:
            running_acc += a * b  # plain Python integer arithmetic -- arbitrary precision,
                                   # so this is a trustworthy independent reference
            total_checks += 1
            if running_acc != acc_after_rtl:
                total_failures += 1
                print(f"  MISMATCH trial={trial_id} term={term_idx}: "
                      f"a={a} b={b} python_acc={running_acc} rtl_acc={acc_after_rtl}")

    print(f"\nChecked {total_checks} RTL accumulator values across {len(trials)} trials.")
    if total_failures == 0:
        print(f"✅ PASS -- RTL matches independent Python integer arithmetic exactly, "
              f"0 mismatches across {total_checks} checks.")
        return 0
    else:
        print(f"❌ FAIL -- {total_failures} of {total_checks} checks mismatched.")
        return 1


if __name__ == "__main__":
    path = sys.argv[1] if len(sys.argv) > 1 else "pe_random_trace.csv"
    sys.exit(main(path))
