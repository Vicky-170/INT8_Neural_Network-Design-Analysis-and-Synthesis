"""

INT8 quantization / dequantization helpers for the systolic array golden model.

Design decision :
    - WEIGHTS  -> symmetric quantization   (zero_point = 0)
    - ACTIVATIONS -> asymmetric quantization (zero_point can be non-zero)

This keeps the PE's core MAC datapath simple: weights need no zero-point
correction term, only activations do. This mirrors what you will build in
RTL later, where the zero-point correction (if any) is handled OUTSIDE the
systolic array (in a requantization / bias-correction stage), not inside
every PE.
"""

import numpy as np

INT8_MIN = -128
INT8_MAX = 127
UINT8_MIN = 0
UINT8_MAX = 255


def compute_symmetric_scale(fp_tensor: np.ndarray) -> float:
    """
    Symmetric quantization scale for a floating-point tensor (typically weights).

    scale = max(|min|, |max|) / 127

    Zero-point is implicitly 0 -- we never store it, by construction.
    """
    max_abs = np.max(np.abs(fp_tensor))
    if max_abs == 0:
        # Degenerate all-zero tensor -- avoid divide-by-zero.
        return 1.0
    return float(max_abs / INT8_MAX)


def quantize_symmetric(fp_tensor: np.ndarray, scale: float) -> np.ndarray:
    """
    Quantize a floating-point tensor to INT8 using symmetric quantization.
    q = round(r / scale), clipped to [-128, 127]
    """
    q = np.round(fp_tensor / scale)
    q = np.clip(q, INT8_MIN, INT8_MAX)
    return q.astype(np.int8)


def dequantize_symmetric(q_tensor: np.ndarray, scale: float) -> np.ndarray:
    """Dequantize INT8 -> float. r = scale * q"""
    return q_tensor.astype(np.float32) * scale


def compute_asymmetric_scale_zp(fp_tensor: np.ndarray, unsigned: bool = False):
    """
    Asymmetric (affine) quantization scale + zero-point for a floating-point
    tensor (typically activations, especially post-ReLU where values are >= 0).

    If unsigned=True, maps onto UINT8 range [0, 255] (natural choice for
    post-ReLU activations, since it wastes none of the 256 codes on
    negative values that never occur).
    If unsigned=False, maps onto INT8 range [-128, 127].

    scale = (max - min) / qmax_range
    zero_point = round(qmin - min / scale)   (chosen so that real 0.0 maps
    exactly onto an integer code, avoiding extra rounding error at the
    most common value in most activation distributions)
    """
    fp_min = float(np.min(fp_tensor))
    fp_max = float(np.max(fp_tensor))

    # Ensure the range always includes 0.0 (standard practice -- guarantees
    # the zero-point is representable and avoids bias in accumulated error).
    fp_min = min(fp_min, 0.0)
    fp_max = max(fp_max, 0.0)

    if unsigned:
        qmin, qmax = UINT8_MIN, UINT8_MAX
    else:
        qmin, qmax = INT8_MIN, INT8_MAX

    if fp_max == fp_min:
        # Degenerate constant tensor.
        return 1.0, qmin

    scale = (fp_max - fp_min) / (qmax - qmin)
    zero_point = round(qmin - fp_min / scale)
    zero_point = int(np.clip(zero_point, qmin, qmax))
    return float(scale), zero_point


def quantize_asymmetric(fp_tensor: np.ndarray, scale: float, zero_point: int,
                         unsigned: bool = False) -> np.ndarray:
    """
    Quantize a floating-point tensor using asymmetric (affine) quantization.
    q = round(r / scale) + zero_point, clipped to the target integer range.
    """
    qmin, qmax = (UINT8_MIN, UINT8_MAX) if unsigned else (INT8_MIN, INT8_MAX)
    q = np.round(fp_tensor / scale) + zero_point
    q = np.clip(q, qmin, qmax)
    dtype = np.uint8 if unsigned else np.int8
    return q.astype(dtype)


def dequantize_asymmetric(q_tensor: np.ndarray, scale: float, zero_point: int) -> np.ndarray:
    """Dequantize using affine mapping. r = scale * (q - zero_point)"""
    return (q_tensor.astype(np.float32) - zero_point) * scale


def quant_error_stats(original_fp: np.ndarray, dequantized_fp: np.ndarray) -> dict:
    """
    Small diagnostic: how much error did quantization introduce?
    Useful to print alongside every test case so quantization error is
    visible, not just assumed to be negligible.
    """
    diff = original_fp.astype(np.float64) - dequantized_fp.astype(np.float64)
    return {
        "max_abs_error": float(np.max(np.abs(diff))),
        "mean_abs_error": float(np.mean(np.abs(diff))),
        "rmse": float(np.sqrt(np.mean(diff ** 2))),
    }

