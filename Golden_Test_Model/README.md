# Python/NumPy Golden Model

A timing or indexing bug is cheap to find in Python (a stack trace, a print statement) and expensive to find in a waveform viewer. Building the reference first means that when RTL simulation disagrees with it, the RTL is the thing to debug.

The model is deliberately plain NumPy, with no PyTorch or TensorFlow, so every line of arithmetic, including quantization, is explicit and defensible.

---

## Design decisions fixed in this phase

| Decision | Choice |
|---|---|
| Dataflow | Output stationary (each PE owns one `C[row][col]`) |
| Operands | INT8 × INT8 |
| Accumulator | INT32 |
| Weight quantization (B) | Symmetric (`zero_point = 0`) |
| Activation quantization (A) | Asymmetric (non-zero zero-point allowed) |
| Zero-point correction | Applied **outside** the array, after accumulation |
| Operand movement | Literal shift registers: A moves right, B moves down, one PE per cycle |
| Input staggering | Row `i` of A delayed `i` cycles, column `j` of B delayed `j` cycles |

The array is a pure integer datapath with no notion of scale or zero-point. This mirrors the planned RTL boundary: a clean `int8 × int8 → int32` MAC in every PE, with quantization bookkeeping in separate pre/post-processing logic.

---


## Repository layout

```

golden_test_model/
   ├── README.md                    
   ├── quant_utils.py
   ├── systolic_golden_model.py
   ├── int8_pipeline.py
   ├── test_golden_model.py
```   

| File | Responsibility |
|---|---|
| `quant_utils.py` | INT8 quantize/dequantize math only: symmetric (weights) and asymmetric (activations), plus error statistics |
| `systolic_golden_model.py` | Cycle-accurate output-stationary array simulator; pure integer datapath |
| `int8_pipeline.py` | End-to-end glue: float → quantize → array → zero-point correction → dequantize → compare with FP32 |
| `test_golden_model.py` | Verification suite (three tests, below) |



---

## How the model works

`SystolicArrayOS(n).run(A, B)` simulates one clock per loop iteration, with two steps per cycle. These map directly onto the planned RTL:

1. **Shift step.** Column 0 / row 0 PEs pull fresh values from the staggered edge feeders. Every other PE inherits its left/upper neighbour's *previous-cycle* register.
2. **MAC step.** Any PE holding both operands, and not yet finished, does `acc += a_reg * b_reg`. A per-PE counter (`terms_done`) raises `done` after `N` terms.

Each cycle is snapshotted into `cycle_log`, so any PE's state can be inspected at any clock edge.

### Mapping to  RTL

| Golden model | RTL equivalent |
|---|---|
| `PEState` (`a_reg`, `b_reg`, `acc`) | `pe.sv` registers |
| Shift step | Non-blocking assignments in `always_ff` |
| MAC step | `int8 * int8` feeding a 32-bit accumulator |
| `terms_done == n` → `done` | Per-PE `done` output (small counter) |
| `_edge_a` / `_edge_b` | External staggering controller / FSM |
| `run()` outer loop | Testbench clock |

### Zero-point correction

Activations use asymmetric quantization, so the raw array output is the sum of products of *codes*, not of real values. The correction is a single post-array term:

```
C_true_int = C_raw − a_zero_point · Σ_k B_int8[k, j]      (per output column j)
C_float    = C_true_int · (a_scale · b_scale)
```

Because weights are symmetric (`b_zero_point = 0`), no other cross-terms appear. Using symmetric quantization for both operands would remove this step entirely, at the cost of wasting code range on non-negative activations.


---

## Verification results

### Test 1: Phase 1 hand-trace reproduction (2×2)

`A = [[1,2],[3,4]]`, `B = [[5,6],[7,8]]` → `C = [[19,22],[43,50]]`

This checks timing, not just the final answer: the per-cycle accumulator values are asserted against an independent shift-register derivation.

| Cycle | Events |
|---|---|
| 0 | PE00 `acc = 5` |
| 1 | PE00 `acc = 19` (done), PE01 `acc = 6`, PE10 `acc = 15` |
| 2 | PE01 `acc = 22` (done), PE10 `acc = 43` (done), PE11 `acc = 18` |
| 3 | PE11 `acc = 50` (done): last PE to finish |

Total: **4 cycles**, matching `3N − 2`. (`*` in the log marks a PE that fired a real MAC that cycle; `.` marks an empty register.)

### Test 2: Randomized integer matmul vs NumPy

200 trials, array sizes 2×2 to 8×8, random INT8 values in [−20, 20]. Every trial matched NumPy's integer matmul **exactly**, and every trial's cycle count equalled `3N − 2`.

<img width="1381" height="866" alt="testcase_1 2" src="https://github.com/user-attachments/assets/db2db31a-87a6-4f18-b0b3-c21efb904832" />

### Test 3: Full INT8 pipeline vs FP32

Synthetic weights are zero-centred normal; synthetic activations are `|normal|`, so non-negative like post-ReLU values. The pipeline is quantize → array → zero-point correction → dequantize.

| N | Activation scale | Activation zero-point | Weight scale | Weight zero-point | Cycles | max abs err | mean abs err | RMSE |
|---|---|---|---|---|---|---|---|---|
| 2 | 0.007217 | −128 | 0.007013 | 0 | 4 | 0.0024 | 0.0009 | 0.0013 |
| 4 | 0.007909 | −128 | 0.014970 | 0 | 10 | 0.0138 | 0.0062 | 0.0069 |
| 8 | 0.008447 | −128 | 0.017675 | 0 | 22 | 0.0310 | 0.0089 | 0.0112 |

<img width="1146" height="852" alt="testcase_3_1" src="https://github.com/user-attachments/assets/0074526d-063a-40eb-9df8-0ea5f34fbce8" />
<img width="667" height="601" alt="testcase_3_2" src="https://github.com/user-attachments/assets/0ff16004-7158-4182-8d3c-1c457ef801a0" />

---

## Observations

- **Cycle counts match `3N − 2`:** 4, 10 and 22 for N = 2, 4, 8.
- **Error grows slowly with N** (max abs 0.0024 → 0.0138 → 0.0310). More accumulated terms mean more rounding error, but it stays small relative to the output magnitudes (the N=8 outputs reach about ±5).
- **Weight zero-point is always 0**, confirming symmetric quantization.
- **Activation zero-point is −128 in every run.** The synthetic activations are all non-negative, so asymmetric quantization maps them to the bottom of the INT8 range. With signed activations the zero-point would move away from −128.
- The pass bound in Test 3 (`max_abs_error < 15%` of the largest true output) is deliberately loose. It exists to catch gross pipeline bugs such as a missing zero-point correction, not to make a tight accuracy claim.

---

