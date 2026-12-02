"""

Verification suite for the golden model.


Three checks, in increasing scope:
  1. Reproduce the EXACT hand-trace (A=[[1,2],[3,4]], B=[[5,6],[7,8]])
     and assert the final result matches C=[[19,22],[43,50]], AND that the
     intermediate cycle-by-cycle accumulator values match what was traced
     by hand.
  2. Randomized NxN integer matmul cross-checked against numpy for many
     sizes and many random trials -- catches indexing bugs that a single
     hand-worked example could hide.
  3. Full INT8 quantize -> array -> dequantize pipeline on floating-point
     matrices, checked against true FP32 matmul, with error reported.
"""

import numpy as np
from int8_pipeline import run_pure_int8_matmul, run_int8_matmul


def test_phase1_hand_trace():
    print("=" * 70)
    print("TEST 1: Reproduce exact Phase 1 hand-trace (2x2)")
    print("=" * 70)

    A = np.array([[1, 2], [3, 4]], dtype=np.int8)
    B = np.array([[5, 6], [7, 8]], dtype=np.int8)

    C, total_cycles, array = run_pure_int8_matmul(A, B, verbose=True)

    expected = np.array([[19, 22], [43, 50]], dtype=np.int32)
    print(f"\nComputed C:\n{C}")
    print(f"Expected C:\n{expected}")
    assert np.array_equal(C, expected), "Final result MISMATCH with expected matmul!"
    # Verified formula (see systolic_golden_model.py module docstring for the
    # full derivation and why this corrects the Phase 1 doc's "2N-1" estimate):
    #   total_cycles = 3N - 2
    assert total_cycles == 4, f"Expected 4 cycles (3N-2 for N=2), got {total_cycles}"

    # Check specific cycle-by-cycle accumulator values, re-derived and verified
    # independently via a literal shift-register simulation (see
    # systolic_golden_model.py docstring). This corrects an error in the
    # original Phase 1 hand-trace, which mis-stated PE11's inputs.
    #   Cycle 0: PE00 acc = 5
    #   Cycle 1: PE00 acc = 19 (done), PE01 acc = 6, PE10 acc = 15
    #   Cycle 2: PE01 acc = 22 (done), PE10 acc = 43 (done), PE11 acc = 18
    #   Cycle 3: PE11 acc = 50 (done) -- the array's last PE to finish
    cycle_data = {c: {(pe.row, pe.col): pe.acc for pe in snap} for c, snap in array.cycle_log}

    assert cycle_data[0][(0, 0)] == 5, f"Cycle 0 PE00 acc should be 5, got {cycle_data[0][(0,0)]}"
    assert cycle_data[1][(0, 0)] == 19, f"Cycle 1 PE00 acc should be 19, got {cycle_data[1][(0,0)]}"
    assert cycle_data[1][(0, 1)] == 6, f"Cycle 1 PE01 acc should be 6, got {cycle_data[1][(0,1)]}"
    assert cycle_data[1][(1, 0)] == 15, f"Cycle 1 PE10 acc should be 15, got {cycle_data[1][(1,0)]}"
    assert cycle_data[2][(0, 1)] == 22, f"Cycle 2 PE01 acc should be 22, got {cycle_data[2][(0,1)]}"
    assert cycle_data[2][(1, 0)] == 43, f"Cycle 2 PE10 acc should be 43, got {cycle_data[2][(1,0)]}"
    assert cycle_data[3][(1, 1)] == 50, f"Cycle 3 PE11 acc should be 50, got {cycle_data[3][(1,1)]}"

    print("\n PASS -- golden model verified cycle-by-cycle against an "
          "independent shift-register derivation.")
    print(f"   (Total simulated cycles: {total_cycles}, matching verified 3N-2 formula)")


def test_random_int8_matmul(num_trials: int = 200):
    print("\n" + "=" * 70)
    print(f"TEST 2: Randomized INT8 matmul vs numpy ({num_trials} trials, sizes 2-8)")
    print("=" * 70)

    rng = np.random.default_rng(seed=42)
    failures = 0
    for trial in range(num_trials):
        n = rng.integers(2, 9)  # array sizes 2x2 through 8x8
        # Keep values small enough that INT8xINT8 products summed N times
        # don't overflow INT32 (they won't at these sizes regardless, but
        # keeping the range realistic/INT8-representative).
        A = rng.integers(-20, 21, size=(n, n)).astype(np.int8)
        B = rng.integers(-20, 21, size=(n, n)).astype(np.int8)

        C_model, total_cycles, _ = run_pure_int8_matmul(A, B, verbose=False)
        C_expected = (A.astype(np.int32) @ B.astype(np.int32))

        if not np.array_equal(C_model, C_expected):
            failures += 1
            print(f"  ❌ Trial {trial} (n={n}) MISMATCH")
            print(f"     A=\n{A}\n     B=\n{B}")
            print(f"     Model=\n{C_model}\n     Expected=\n{C_expected}")
        expected_cycles = 3 * n - 2  # verified formula -- see golden model docstring
        if total_cycles != expected_cycles:
            print(f"  ❌ Trial {trial} (n={n}) cycle count mismatch: "
                  f"got {total_cycles}, expected {expected_cycles}")
            failures += 1

    if failures == 0:
        print(f"PASS -- all {num_trials} random trials (sizes 2-8) matched "
              f"numpy's integer matmul exactly, with correct cycle counts.")
    else:
        print(f"❌ FAIL -- {failures} of {num_trials} trials failed.")
    assert failures == 0


def test_full_int8_pipeline():
    print("\n" + "=" * 70)
    print("TEST 3: Full INT8 pipeline (quantize -> array -> dequantize) vs FP32")
    print("=" * 70)

    rng = np.random.default_rng(seed=7)

    for n in [2, 4, 8]:
        # Simulate a plausible weight matrix (roughly zero-centered) and
        # activation matrix (post-ReLU-like: non-negative, some zeros).
        B_fp = rng.normal(loc=0.0, scale=1.0, size=(n, n)).astype(np.float32)   # weights
        A_fp = np.abs(rng.normal(loc=0.5, scale=1.0, size=(n, n))).astype(np.float32)  # activations, non-negative

        result = run_int8_matmul(A_fp, B_fp, verbose=False)

        print(f"\n--- N={n} ---")
        print(f"  Activation quant: scale={result['a_scale']:.6f}, "
              f"zero_point={result['a_zero_point']}")
        print(f"  Weight quant:     scale={result['b_scale']:.6f}, "
              f"zero_point={result['b_zero_point']}")
        print(f"  Total cycles: {result['total_cycles']}")
        print(f"  True FP32 result:\n{result['C_true_fp']}")
        print(f"  Dequantized INT8-pipeline result:\n{result['C_dequant']}")
        stats = result['error_stats']
        print(f"  Error vs true FP32: max_abs={stats['max_abs_error']:.4f}, "
              f"mean_abs={stats['mean_abs_error']:.4f}, rmse={stats['rmse']:.4f}")

        # Sanity bound: with proper zero-point correction, error should be
        # small (bounded by quantization step size), not wildly off.
        # This is a loose bound just to catch gross pipeline bugs, not a
        # tight accuracy claim.
        rel_scale = max(np.max(np.abs(result['C_true_fp'])), 1e-6)
        assert stats['max_abs_error'] < 0.15 * rel_scale, \
            f"Quantization error suspiciously large for N={n} -- check zero-point correction"

    print("\nPASS -- full INT8 pipeline produces results close to true FP32 "
          "matmul, with the zero-point correction working as expected.")


if __name__ == "__main__":
    test_phase1_hand_trace()
    test_random_int8_matmul()
    test_full_int8_pipeline()
    print("\n" + "=" * 70)
    print("ALL TESTS PASSED")
    print("=" * 70)

