# 2×2 INT8 Output-Stationary Systolic Array

This directory contains the **processing-array stage** of the INT8 systolic-array
accelerator project: the verified single Processing Element  assembled
into a **2×2 output-stationary systolic array** that computes `C = A × B` for signed
INT8 matrices with INT32 accumulation — plus the full verification stack
(directed testbench, randomized testbench, Python golden models, CSV result
checking, waveform inspection and a synthesis flow).

| Quick facts | |
|---|---|
| Dataflow | Output-stationary (A → left edge, B ↓ top edge, partial sums stay local) |
| Precision | signed INT8 × signed INT8 → INT32 accumulate (parameterizable widths) |
| Array size | 2×2 PEs, fully registered PE-to-PE forwarding |
| Latency | **3N−1 = 5 active cycles** (N=2) + 1 start pulse; `done` on the 6th edge |
| Random verification | 1000 array-level trials + 4000 PE-level accumulator checks — **0 mismatches** |
| Simulator / tools | Icarus Verilog (`-g2012`), GTKWave, Yosys, Python 3 + NumPy |
| Status | RTL + TBs + golden models + CSV verification complete; generic synthesis log to be attached in `synth/` |

---

## 1. Architecture

### 1.1 Dataflow

The array uses the **output-stationary** dataflow, frozen before RTL coding:

- **A** (activations) enters from the **left edge** and shifts **right** one PE per cycle.
- **B** (weights) enters from the **top edge** and shifts **down** one PE per cycle.
- Each PE permanently owns the accumulator for its C element: PE(row, col) computes
  `C[row][col] = Σₖ A[row][k] · B[k][col]` locally. No partial sums ever cross a wire —
  only single operands move, which is what makes the array systolic and scalable.
- All PE-to-PE communication is **registered** (one clock edge per hop).
- `clear_acc` initializes the accumulators for a new operation; `en` gates all state.

```text
                 b_edge_col0        b_edge_col1
                  (B col 0)          (B col 1)
                      │                  │
                      ▼                  ▼
 a_edge_row0 ──► ┌────────────┐  a    ┌────────────┐
   (A row 0)     │    PE00    │ ────► │    PE01    │
                 │ acc = C00  │       │ acc = C01  │
                 └──────┬─────┘       └──────┬─────┘
                        │ b                  │ b
                        ▼                    ▼
 a_edge_row1 ──► ┌────────────┐  a    ┌────────────┐
   (A row 1)     │    PE10    │ ────► │    PE11    │
                 │ acc = C10  │       │ acc = C11  │
                 └────────────┘       └────────────┘
```

Wiring (four independent internal nets, no shared/ambiguous signals):

```text
PE00.a_out → PE01.a_in      PE00.b_out → PE10.b_in
PE10.a_out → PE11.a_in      PE01.b_out → PE11.b_in
```

### 1.2 PE microarchitecture (`src/pe.sv`)

The Stage-3 PE is reused **unmodified**, four times. Per PE:

- **Registered operand forwarding** — `a_reg` / `b_reg` capture the inputs every enabled
  clock edge and drive `a_out` / `b_out`, forming the systolic pipeline.
- **Signed 8×8 multiply** — 16-bit product, sign-extended to the 32-bit accumulator width.
- **Carry-save accumulator (CSA)** — instead of a 32-bit carry-propagate adder in the
  per-cycle path, the accumulator is held as *two* registers (`acc_sum_reg`,
  `acc_carry_reg`). Each cycle a 3:2 compressor folds `{sum, carry, product}`:

  ```systemverilog
  csa_sum   = acc_sum_reg ^ acc_carry_reg ^ product_ext;
  csa_carry = ( (acc_sum_reg & acc_carry_reg)
              | (acc_sum_reg & product_ext)
              | (acc_carry_reg & product_ext) ) << 1;
  ```

  The final carry-propagate addition happens **only at the output port**
  (`acc_out = acc_sum_reg + acc_carry_reg`), never inside the per-cycle loop —
  the per-edge combinational path is a flat XOR/majority network, which keeps the
  critical path short for synthesis.
- **`clear_acc`** zeroes both accumulator registers (used by the array to start a fresh
  matrix multiply; the in-flight product is deliberately discarded).
- **`en`** gates every state update (stall support), **`rst_n`** is an async active-low reset.

### 1.3 Array controller (`src/array_2x2.sv`)

A small FSM with a 4-bit cycle counter drives the injection schedule:

- `en = start || active` — the array clocks the PEs from the `start` pulse until completion.
- `cur_cycle = start ? 0 : cycle_cnt` — the cycle index in effect *this* cycle.
- `done` is registered when the counter reaches `total_cycles − 1`.

---

## 2. Directory layout

```text
Array_2x2/
├── src/
│   ├── pe.sv                     # Stage-3 processing element (reused unmodified)
│   ├── array_2x2.sv              # 2×2 array: edge schedule, clear decode, done FSM
│   ├── tb_array_2x2.sv           # TB 1 — directed, self-checking (9 scenarios)
│   ├── tb_array_random.sv        # TB 2 — 1000 randomized trials → CSV trace
│   └── tb_array_waveform.sv      # TB 3 — worked-example VCD generator
├── python/
│   ├── systolic_golden_model.py  # Phase-2 cycle-accurate N×N golden model (engine)
│   ├── array_2x2_golden_model.py # RTL-protocol wrapper (load / step / done)
│   ├── compare_array_vs_golden.py # CSV ↔ NumPy matmul checker (the sign-off gate)
│   └── inspect_waveform.py       # VCD parser → per-PE register-state table
├── results/
│   ├── array_random_trace.csv    # 1000 randomized array-level trials (RTL output)
│   └── pe_random_trace.csv       # 500 PE-level trials × 8 MACs = 4000 checks
├── synth/                        # Yosys script + log + netlist
├── simulations and waves/        # VCD dumps + waveform screenshots
└── README.md
```



---

## 3. Interfaces

### 3.1 Processing element (`pe`)

| Port | Dir | Width | Description |
|---|---|:---:|---|
| `clk`, `rst_n` | in | 1 | Clock, async active-low reset |
| `en` | in | 1 | State-update gate (stall when low) |
| `clear_acc` | in | 1 | Zero the accumulator next enabled edge |
| `a_in` / `b_in` | in | 8 signed | Operand inputs (from left / top neighbor or array edge) |
| `a_out` / `b_out` | out | 8 signed | Registered forwarding to right / bottom neighbor |
| `acc_out` | out | 32 signed | `acc_sum + acc_carry` — the PE's C element |

### 3.2 Array (`array_2x2`)

| Port | Dir | Width | Description |
|---|---|:---:|---|
| `start` | in | 1 | 1-cycle pulse: begin a new `A×B` transaction |
| `a_row0_0`, `a_row0_1` | in | 8 signed | A row 0: `A[0][0]`, `A[0][1]` |
| `a_row1_0`, `a_row1_1` | in | 8 signed | A row 1: `A[1][0]`, `A[1][1]` |
| `b_col0_0`, `b_col0_1` | in | 8 signed | B column 0, top→bottom order: `B[0][0]`, `B[1][0]` |
| `b_col1_0`, `b_col1_1` | in | 8 signed | B column 1, top→bottom order: `B[0][1]`, `B[1][1]` |
| `c00`…`c11` | out | 32 signed | The four C elements (hold final values after `done`) |
| `done` | out | 1 | High once all four accumulators hold their final results |

Naming convention: `a_rowR_C = A[R][C]`, `b_colC_R = B[R][C]` — i.e. B ports are
grouped **by column** and ordered top-to-bottom, matching the physical feed order.

---

## 4. Timing

### 4.1 Injection schedule

Operand staggering is encoded directly in the edge-feed tables of `array_2x2.sv`
(row *i* of A is delayed by *i* cycles, column *j* of B by *j* cycles):

| `cur_cycle` | `a_edge_row0` → PE00 | `a_edge_row1` → PE10 | `b_edge_col0` → PE00 | `b_edge_col1` → PE01 |
|:---:|:---:|:---:|:---:|:---:|
| 0 | `A[0][0]` | — | `B[0][0]` | — |
| 1 | `A[0][1]` | `A[1][0]` | `B[1][0]` | `B[0][1]` |
| 2 | — | `A[1][1]` | — | `B[1][1]` |
| ≥ 3 | `0` | `0` | `0` | `0` |

`clear_acc` is pulsed per PE exactly on `cur_cycle == row + col`
(PE00 at 0, PE01/PE10 at 1, PE11 at 2) so every accumulator starts clean just
before its first real operand pair arrives.

### 4.2 Latency

- **Active cycles: `3N − 1` = 5 for N = 2.** A PE needs all N of its terms; the last term
  for the bottom-right PE must (a) wait out the row/column stagger, (b) propagate
  across (N−1) **registered** forwarding hops, and (c) be the last-arriving operand.
- **`done` rises on the 6th rising edge after `start` is asserted** (1 start-pulse edge
  + 5 active edges), and at that same edge `C11` completes — all four outputs are
  then stable. Measured: **6 cycles in 1000/1000 randomized trials** (CSV `cycles` column).
- **Design note — why 3N−1 and not the golden model's 3N−2:** the Phase-2 abstract model
  (§5) completes in `3N−2 = 4` cycles because it models operand arrival and the MAC in
  the same simulated step. The real RTL adds **one extra cycle for the registered
  forwarding hop**: a value captured by a neighbor's register on edge *k* is only visible
  on that neighbor's output during the *next* cycle, so the bottom-right PE's second term
  lands one edge later than the abstract schedule. The injection table above is the
  golden model's stagger **shifted by this real-hardware hop** — confirmed by waveform
  inspection (`inspect_waveform.py`) and by the randomized suite.
- Back-to-back transactions are supported: a new `start` may be asserted right after
  `done` with no reset in between (TB 1, Test 8 — no cross-contamination).

### 4.3 Worked example, cycle by cycle

`A = [[1, 2], [3, 4]]`, `B = [[5, 6], [7, 8]]` → expected `C = [[19, 22], [43, 50]]`.
Edges are numbered relative to the `start` pulse (E0 = the edge that samples `start=1`);
each cell shows the PE's `(a_reg, b_reg, acc)` **after** that edge — exactly the table
`inspect_waveform.py` reconstructs from the VCD:

| Edge | Cycle | PE00 | PE01 | PE10 | PE11 | Notes |
|:---:|:---:|:---:|:---:|:---:|:---:|---|
| E0 | start | (1, 5, **0**) | (0, 0, 0) | (0, 0, 0) | (0, 0, 0) | controller arms; PE00 pre-loaded, acc cleared |
| E1 | c0 | (1, 5, **0**) | (1, 0, 0) | (0, 5, 0) | (0, 0, 0) | c0 operands stable; PE00 clear re-fires (harmless) |
| E2 | c1 | (2, 7, **5**) | (1, 6, **0**) | (3, 5, **0**) | (0, 0, 0) | MAC 1×5 done; PE01/PE10 cleared + loaded |
| E3 | c2 | (0, 0, **19**) | (2, 8, **6**) | (4, 7, **15**) | (3, 6, **0**) | MACs 2×7, 1×6, 3×5 done → **C00 final** |
| E4 | c3 | (0, 0, **19**) | (0, 0, **22**) | (0, 0, **43**) | (4, 8, **18**) | MACs 2×8, 4×7, 3×6 done → **C01, C10 final** |
| E5 | c4 | (0, 0, **19**) | (0, 0, **22**) | (0, 0, **43**) | (0, 0, **50**) | MAC 4×8 done → **C11 final, done = 1** |

Eight scalar MACs (2 per PE) produce the correct result. Because `en = start || active`,
the PEs also clock on the start-pulse edge itself; this is harmless — the c0 edge inputs
are presented for two consecutive edges and `clear_acc` re-fires on both, so nothing
double-counts. Outputs become valid in staggered order **C00 → C01/C10 → C11**, and
`done` rises at the same edge that completes `C11`.

---

## 5. Verification

The flow follows the project-wide discipline:
**Python golden model → random vectors → RTL simulation → CSV capture → Python
comparison → waveform inspection → synthesis.**

| File | Role |
|---|---|
| `python/systolic_golden_model.py` | Phase-2 **cycle-accurate golden model**: literal shift-register simulation of the N×N array with per-PE state, row/column staggering, INT8×INT8→INT32 MACs. Independently validated against NumPy integer matmul across N = 2…8. Deliberately the most literal, least "clever" model of what the RTL does. |
| `python/array_2x2_golden_model.py` | Wraps the engine with the **RTL's own protocol** (`load()` ≙ `start`, `step()` ≙ one clock, exposed `.c00…c11` / `.done`), so Python-side tests drive the same transaction sequence a testbench would. `compute_expected()` provides a second, even more independent reference (plain `A @ B`). |
| `python/compare_array_vs_golden.py` | **Sign-off gate**: reads the RTL-produced CSV, recomputes every trial with NumPy int32 matmul, checks all four C outputs and `done`; on failure writes a full `array_random_failures.csv` and prints the first offenders. |
| `python/inspect_waveform.py` | Parses the VCD and reconstructs every PE's `a_reg / b_reg / acc` at every rising edge — a real-simulator-derived cycle table (used to audit §4.3) without hand-reading GTKWave. |

### 5.1 Directed tests (`src/tb_array_2x2.sv`)

Self-checking, 53 assertions, `$fatal` on any failure. Expected values are embedded in
the TB and compared with `!==` (X-propagation-safe):

1. **Basic** — `[[1,2],[3,4]] × [[5,6],[7,8]]` → `[[19,22],[43,50]]`
2. **Zero matrix** — all-zero A → all-zero C
3. **Identity** — B = I → C = A (incl. negative elements)
4. **All-negative operands** — sign handling of both datapaths
5. **INT8 bounds** — `±127/−128` mix: `127·127 + 127·(−128) = −127`, `(−128)·127 + (−128)·(−128) = 128`
6. **Mixed signs** — `[[5,−3],[−7,2]] × [[−4,6],[8,−1]]` → `[[−44,33],[44,−44]]`
7. **Reset mid-operation** — `rst_n` asserted 2 cycles after `start` → all outputs 0, `done` 0
8. **Back-to-back** — two different matmuls with no reset between; no state leakage
9. **`done` timing** — `done` low before and during all 5 active cycles, rises exactly on the 6th edge, values still correct

<img width="750" height="845" alt="Screenshot 2026-09-24 103008" src="https://github.com/user-attachments/assets/5be060f4-8ad3-458b-b376-6a8792680e7d" />
<img width="838" height="775" alt="Screenshot 2026-09-24 102934" src="https://github.com/user-attachments/assets/321c0117-2905-4556-8d1d-503a6556ea3c" />


### 5.2 Randomized verification

| Level | Testbench | Trials | Checks per trial | Seed |
|---|---|:---:|:---:|---|
| Array (`array_2x2`) | `tb_array_random.sv` | 1000 | 4 C outputs + `done` + latency | `32'hFEEDBEE5` |
| PE (`pe`) | PE-level regression of the Stage-3 building block | 500 | 8 sequential MAC terms, running accumulator | — |

<img width="1032" height="130" alt="Screenshot 2026-09-24 104832" src="https://github.com/user-attachments/assets/54bd382c-7ca8-48fe-bcde-be02637c628d" />


Operands span the **full INT8 range** (−128…127, both extremes exercised). Every trial
logs to CSV; the committed traces in `results/` are the raw RTL simulation output.

### 5.3 How to reproduce

```bash
### 1. Directed suite (self-checking, prints PASS per check)
iverilog -g2012 -o sim_array src/pe.sv src/array_2x2.sv src/tb_array_2x2.sv
vvp sim_array

### 2. Randomized suite (writes array_random_trace.csv — 1000 trials)
iverilog -g2012 -o sim_random src/pe.sv src/array_2x2.sv src/tb_array_random.sv
vvp sim_random

### 3. Sign off against the independent golden reference
python3 python/compare_array_vs_golden.py array_random_trace.csv

### 4. Waveform capture + automated per-PE cycle-table audit
iverilog -g2012 -o sim_waves src/pe.sv src/array_2x2.sv src/tb_array_waveform.sv
vvp sim_waves
gtkwave array_2x2_waveform.vcd
python3 python/inspect_waveform.py array_2x2_waveform.vcd
```

The TBs write `array_random_trace.csv` / `*.vcd` to the working directory — move them
into `results/` / `simulations and waves/` (or run from there). The committed CSVs can
be re-verified anytime **without simulating**:
`python3 python/compare_array_vs_golden.py results/array_random_trace.csv`.

---

## 6. Results

All numbers below come from the committed CSV traces (`results/`) and were
independently re-verified with plain integer arithmetic / NumPy — every figure in
this section is reproducible from the files in this repo.

### 6.1 Sign-off summary

```text
Checked 1000 randomized RTL matrix-multiply trials.
 PASS -- RTL matches independent NumPy matmul exactly,
         0 mismatches across 1000 trials.
```

```text
Checked 4000 RTL accumulator values across 500 trials.
 PASS -- RTL matches independent Python integer arithmetic exactly,
         0 mismatches across 4000 checks.
```


| Check | Coverage | Mismatches | Result |
|---|:---:|:---:|:---:|
| Array-level: all four C outputs vs NumPy int32 matmul | 1000 trials × 4 outputs = 4000 output comparisons | **0** | ✅ PASS |
| Array-level: `done` flag behavior | 1000 / 1000 trials | — | ✅ PASS |
| Array-level: transaction latency consistency | 1000 / 1000 trials at 6 cycles | — | ✅ PASS |
| PE-level: running accumulator vs Python integer arithmetic | 500 trials × 8 MACs = 4000 accumulator checks | **0** | ✅ PASS |
| Operand coverage | full INT8 range −128…127 at both levels (both extremes exercised) | — | ✅ |

Overflow headroom: the largest magnitude result seen in random verification was
**|C| = 28 356** — far below the INT32 accumulator limit (±2.1 × 10⁹); worst-case
theoretical K=2 result is 2 × 128 × 128 = 32 768, so INT32 accumulation can never
overflow for this array size.

### 6.2 Sample of `results/array_random_trace.csv` (first 5 of 1000 trials)

Full columns: `trial, a00, a01, a10, a11, b00, b01, b10, b11, c00, c01, c10, c11, cycles, done`

| trial | A | B | C = A×B (RTL) | cycles | done |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | [[−21, 41], [49, −24]] | [[−85, −47], [−63, 118]] | [[−798, 5825], [−2653, −5135]] | 6 | 1 |
| 1 | [[99, −66], [125, 118]] | [[−121, 30], [−62, −85]] | [[−7887, 8580], [−22441, −6280]] | 6 | 1 |
| 2 | [[49, 116], [−123, 77]] | [[118, 76], [−37, 80]] | [[1490, 13004], [−17363, −3188]] | 6 | 1 |
| 3 | [[95, 40], [−99, 59]] | [[−28, 42], [79, −70]] | [[500, 1190], [7433, −8288]] | 6 | 1 |
| 4 | [[−61, 93], [−37, −89]] | [[−122, 44], [56, −60]] | [[12650, −8264], [−470, 3712]] | 6 | 1 |

Statistics over all 1000 rows: `cycles` histogram = {6: 1000}; `done` = 1 on every row;
A and B both cover [−128, 127] (71 operand slots sit exactly on the ± extremes).

### 6.3 Sample of `results/pe_random_trace.csv` (trial 0, all 8 MAC terms)

Columns: `trial, term_idx, a, b, acc_after`. The checker rebuilds the running sum
`accₖ = accₖ₋₁ + a·b` in Python and compares every `acc_after` — this is the
cycle-accurate check of the PE's carry-save accumulator chain:

| trial | term | a | b | acc_after (RTL) | Python running check |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | 0 | −50 | 45 | −2250 | −2250 ✅ |
| 0 | 1 | −29 | 3 | −2337 | −2337 ✅ |
| 0 | 2 | −9 | 58 | −2859 | −2859 ✅ |
| 0 | 3 | −124 | 48 | −8811 | −8811 ✅ |
| 0 | 4 | −126 | −123 | 6687 | 6687 ✅ |
| 0 | 5 | −8 | 20 | 6527 | 6527 ✅ |
| 0 | 6 | 110 | −10 | 5427 | 5427 ✅ |
| 0 | 7 | 46 | −8 | 5059 | 5059 ✅ |

500 trials × 8 terms = 4000 accumulator values, 0 mismatches — the PE that the array
instantiates four times is verified bit-exactly against pure integer arithmetic,
including sign flips across the accumulator (−8811 → +6687 within one chain).

### 6.4 Waveform results (`tb_array_waveform.sv`)

The dedicated waveform TB runs the §4.3 worked example and dumps
`array_2x2_waveform.vcd` (full hierarchy, all four PE internals). Expected console
output:

<img width="1920" height="1020" alt="array_2x2_waveform" src="https://github.com/user-attachments/assets/88f2b0de-f233-449b-b15e-55916cd53685" />

```text
Final: c00=19 c01=22 c10=43 c11=50 done=1
Waveform written to array_2x2_waveform.vcd
```

The VCD was audited with `python/inspect_waveform.py`, which reconstructs the
per-PE `(a_reg, b_reg, acc)` table at every rising edge straight from simulator
output — confirming the A→right / B↓down movement, the 2-MAC-per-PE schedule and
the staggered output-valid order documented in §4.3. Screenshot captures live in
`simulations and waves/`.

---

## 7. Synthesis (`synth/`)



```bash
yosys -s synth/synth_array_2x2.ys | tee synth/yosys_array_2x2.log
grep -A20 "=== array_2x2 ===" synth/yosys_array_2x2.log   # cell statistics
```


---


