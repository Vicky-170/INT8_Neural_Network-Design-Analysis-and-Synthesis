"""
compare_array_vs_golden.py
----------------------------

Reads array_random_trace.csv (produced by tb_array_random.sv running
under Icarus Verilog -- i.e. REAL RTL simulation output), i
"""

import csv
import sys
import numpy as np


def main(csv_path: str = "array_random_trace.csv",
         failures_path: str = "array_random_failures.csv"):
    total = 0
    failures = []

    with open(csv_path, newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            total += 1
            a00, a01, a10, a11 = (int(row[k]) for k in ("a00", "a01", "a10", "a11"))
            b00, b01, b10, b11 = (int(row[k]) for k in ("b00", "b01", "b10", "b11"))
            c00_rtl, c01_rtl, c10_rtl, c11_rtl = (
                int(row[k]) for k in ("c00", "c01", "c10", "c11")
            )
            done_rtl = int(row["done"])

            A = np.array([[a00, a01], [a10, a11]], dtype=np.int32)
            B = np.array([[b00, b01], [b10, b11]], dtype=np.int32)
            C_expected = A @ B  # plain NumPy int32 matmul -- independent reference

            mismatch = (
                c00_rtl != C_expected[0, 0] or c01_rtl != C_expected[0, 1] or
                c10_rtl != C_expected[1, 0] or c11_rtl != C_expected[1, 1] or
                done_rtl != 1
            )
            if mismatch:
                failures.append({
                    **row,
                    "expected_c00": int(C_expected[0, 0]),
                    "expected_c01": int(C_expected[0, 1]),
                    "expected_c10": int(C_expected[1, 0]),
                    "expected_c11": int(C_expected[1, 1]),
                })

    print(f"Checked {total} randomized RTL matrix-multiply trials.")
    if not failures:
        print(f" PASS -- RTL matches independent NumPy matmul exactly, "
              f"0 mismatches across {total} trials.")
        return 0
    else:
        print(f"FAIL -- {len(failures)} of {total} trials mismatched. "
              f"Full details written to {failures_path}.")
        fieldnames = list(failures[0].keys())
        with open(failures_path, "w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(failures)
        # Print the first few failures inline for immediate visibility.
        for fail in failures[:5]:
            print(f"  Trial {fail['trial']}: A=[[{fail['a00']},{fail['a01']}],"
                  f"[{fail['a10']},{fail['a11']}]] "
                  f"B=[[{fail['b00']},{fail['b01']}],[{fail['b10']},{fail['b11']}]] "
                  f"RTL=({fail['c00']},{fail['c01']},{fail['c10']},{fail['c11']}) "
                  f"expected=({fail['expected_c00']},{fail['expected_c01']},"
                  f"{fail['expected_c10']},{fail['expected_c11']})")
        return 1


if __name__ == "__main__":
    csv_arg = sys.argv[1] if len(sys.argv) > 1 else "array_random_trace.csv"
    sys.exit(main(csv_arg))

