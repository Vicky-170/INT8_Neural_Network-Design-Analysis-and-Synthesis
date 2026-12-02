"""
Ties quant_utils.py and systolic_golden_model.py together into the full
end-to-end flow: 
floating-point matrices -> INT8 quantize -> run through
the systolic array golden model -> dequantize -> compare against true
floating-point matmul.

This is the "does the whole INT8 story actually work" script -- it
answers: if I quantize, compute in INT8, and dequantize, how close do I
get to the true FP32 answer? This is exactly the question every real
inference accelerator has to answer, and exactly what Phase 1 Section 5
set up the machinery for.
"""

import numpy as np
from quant_utils import (
    compute_symmetric_scale, quantize_symmetric, dequantize_symmetric,
    compute_asymmetric_scale_zp, quantize_asymmetric, dequantize_asymmetric,
    quant_error_stats,
)
from systolic_golden_model import SystolicArrayOS


def run_int8_matmul(A_fp: np.ndarray, B_fp: np.ndarray, verbose: bool = False):
    """
    Full pipeline for one A @ B matrix multiply using the Phase 1 decision:
        weights (B)     -> symmetric INT8 quantization
        activations (A) -> asymmetric INT8 quantization

    NOTE on convention: in this project, B is treated as the "weight"
    matrix and A as the "activation" matrix, matching how a real NN layer
    would present operands to the array (output = weights @ activations
    or activations @ weights, depending on layout convention -- the
    dataflow and quantization policy don't care which side is which,
    only that we're consistent about it).

    Returns a dict with every intermediate value, so you can inspect
    exactly where quantization error enters the pipeline.
    """
    n = A_fp.shape[0]
    assert A_fp.shape == (n, n) and B_fp.shape == (n, n), "A and B must be square and equal size"

    # --- Quantize ---
    a_scale, a_zp = compute_asymmetric_scale_zp(A_fp, unsigned=False)
    A_int8 = quantize_asymmetric(A_fp, a_scale, a_zp, unsigned=False)

    b_scale = compute_symmetric_scale(B_fp)
    B_int8 = quantize_symmetric(B_fp, b_scale)

    # --- Run through the golden model systolic array ---
    # NOTE: the array itself does a raw INT8 x INT8 MAC. Because A uses a
    # non-zero zero-point, the raw accumulator value is NOT yet the true
    # sum of products of the *real* numbers -- it's the sum of products of
    # the *quantized codes*. The zero-point correction has to be applied
    # during dequantization (this is exactly the "cross-term" cost flagged
    # in Phase 1 Section 5 -- we are deliberately paying it in software
    # here, OUTSIDE the array, rather than inside every PE).
    array = SystolicArrayOS(n)
    C_int32_raw, total_cycles = array.run(A_int8, B_int8, verbose=verbose)

    # --- Correct for A's zero-point, then dequantize ---
    # True product sum: sum_k (A[i,k] - a_zp) * B[k,j]
    #                  = sum_k A_int8[i,k]*B_int8[k,j]   <- this is C_int32_raw
    #                    - a_zp * sum_k B_int8[k,j]
    b_col_sums = np.sum(B_int8.astype(np.int32), axis=0)  # sum over k, per column j
    C_int32_corrected = C_int32_raw - a_zp * b_col_sums[np.newaxis, :]

    C_dequant = C_int32_corrected.astype(np.float32) * (a_scale * b_scale)

    # --- Ground truth, for comparison ---
    C_true_fp = A_fp @ B_fp

    error_stats = quant_error_stats(C_true_fp, C_dequant)

    return {
        "A_fp": A_fp, "B_fp": B_fp,
        "A_int8": A_int8, "B_int8": B_int8,
        "a_scale": a_scale, "a_zero_point": a_zp,
        "b_scale": b_scale, "b_zero_point": 0,
        "C_int32_raw": C_int32_raw,
        "C_int32_corrected": C_int32_corrected,
        "C_dequant": C_dequant,
        "C_true_fp": C_true_fp,
        "total_cycles": total_cycles,
        "error_stats": error_stats,
        "array": array,  # keep reference so cycle_log is inspectable
    }


def run_pure_int8_matmul(A_int8: np.ndarray, B_int8: np.ndarray, verbose: bool = False):
    """
    Simpler entry point for when you already have INT8 matrices and just
    want the raw integer matmul result with no quantization/dequant step
    at all (e.g. reproducing the exact Phase 1 hand-trace, where the
    numbers 1,2,3,4,5,6,7,8 ARE the INT8 values directly, not something
    quantized from floats).
    """
    n = A_int8.shape[0]
    array = SystolicArrayOS(n)
    C_int32, total_cycles = array.run(A_int8, B_int8, verbose=verbose)
    return C_int32, total_cycles, array

