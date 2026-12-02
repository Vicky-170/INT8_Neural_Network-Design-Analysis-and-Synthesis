# Processing Element (PE) — INT8 Systolic Array

| | |
|---|---|
| **RTL** | SystemVerilog (`pe.sv`), simulated with Icarus Verilog (`-g2012`) |
| **Golden model** | Independent Python 3 integer arithmetic (`compare_pe_vs_golden.py`) |
| **Verification status** | ✅ **4,011 / 4,011 checks pass** (11 directed + 4,000 randomized), 0 mismatches |

The PE is the compute cell of the array. Once per clock cycle it multiplies two signed INT8 operands, accumulates the product into a 32-bit running partial sum, and **forwards both operands to its neighboring PEs** — the forwarding is what makes it a *systolic* element rather than a standalone MAC. This folder contains the RTL, two self-checking testbenches, the independent Python cross-checker, and the raw simulation trace.

---

## Files

| File | What it is |
|---|---|
| `pe.sv` | The PE RTL — parametrizable (`data_width = 8`, `acc_width = 32`) |
| `tb_pe.sv` | Directed, self-checking testbench — reproduces the Phase 2 golden-model PE00 trace plus corner cases (11 checks) |
| `tb_pe_random.sv` | Randomized testbench — 500 seeded trials × 8 terms, logs every operand and every intermediate accumulator value to CSV |
| `compare_pe_vs_golden.py` | Independent Python checker — recomputes and diffs **all 4,000** logged accumulator values |
| `pe_random_trace.csv` | Raw simulation trace produced by `tb_pe_random.sv` (4,000 rows) |
| `README.md` | 

---

## PE architecture

### Datapath

```mermaid
flowchart LR
    ain["a_in<br>(signed 8b)"] --> areg["a_reg"]
    bin["b_in<br>(signed 8b)"] --> breg["b_reg"]
    areg --> mul["signed 8×8 multiplier<br>16-bit product p"]
    breg --> mul
    mul --> csa["3:2 carry-save adder<br>sum' = s ⊕ c ⊕ p<br>carry' = majority(s,c,p) ≪ 1"]
    sreg["acc_sum_reg<br>(32b)"] --> csa
    creg["acc_carry_reg<br>(32b)"] --> csa
    csa -->|"next sum"| sreg
    csa -->|"next carry"| creg
    sreg --> outadd["32-bit carry-propagate add<br>(combinational — output path only)"]
    creg --> outadd
    outadd --> accout["acc_out<br>(signed 32b)"]
    areg --> aout["a_out → right neighbor"]
    breg --> bout["b_out → down neighbor"]
```

The PE keeps exactly four registers — `a_reg` (8b), `b_reg` (8b), `acc_sum_reg` (32b), `acc_carry_reg` (32b) — 80 flops of state.

### Clock-by-clock behavior

| Condition | Behavior |
|---|---|
| `rst_n = 0` (asynchronous) | Full hardware reset: `a_reg`, `b_reg`, and both accumulator registers → 0 |
| Clock edge, `en = 1`, `clear_acc = 1` | New operands registered & forwarded; accumulator cleared (starts a fresh matmul) — `clear_acc` takes priority over accumulation |
| Clock edge, `en = 1`, `clear_acc = 0` | New operands registered & forwarded; `(sum, carry)` ← carry-save sum of `acc_sum_reg + acc_carry_reg + a_reg_old × b_reg_old` |
| Clock edge, `en = 0` | **All state held** — no forwarding, no accumulation |
| Any time (combinational) | `acc_out = acc_sum_reg + acc_carry_reg`, `a_out = a_reg`, `b_out = b_reg` |

### Key design decisions

- **Carry-save accumulator.** Instead of a single 32-bit register updated through a full 32-bit carry-propagate add every cycle, the accumulator is held as a redundant `(sum, carry)` pair. The per-cycle sequential path is only *multiply → 3:2 compress* (XOR / majority logic); the carry-propagate addition sits **outside the feedback loop**, computing `acc_out` combinationally when the result is read. The pair is invariant-equivalent to the true total modulo 2³², so `acc_out` is exact whenever the real result fits in 32 bits — and the worst case for 8 accumulated INT8 terms is 8 × 128 × 128 = 131,072, far inside that. Externally visible timing (`acc_out` after each edge) is identical to a plain registered accumulator, which is exactly what `tb_pe.sv` confirms against the golden model.
- **Widths.** Operands are 8-bit signed (INT8, fixed by the project). The product needs the full 2×8 = 16 bits (no truncation). The 32-bit accumulator is a deliberate, generous choice: ~18 bits would technically suffice for 8 terms, but 32 bits matches the convention of most real INT8 accelerators, is a clean power-of-two, and gives headroom to grow the array well past 8×8 without revisiting the width.
- **`en` freezes everything.** The golden model never needed a stall concept, but the RTL gates *both* forwarding and accumulation behind `en`. This lets a future controller pause the whole array cleanly (e.g., on a memory stall) without corrupting in-flight partial sums.
- **Two reset mechanisms.** `rst_n` (async, active-low) is for "the chip just powered on"; `clear_acc` (synchronous) is for "this matmul is done, start the next one" — a real array runs many matrix multiplies, while the golden model only modeled one run. That gap is closed deliberately here.
- **Unconditional forwarding.** `a_reg`/`b_reg` load on *every* enabled edge, even after this PE's own accumulation is done — a "finished" PE must keep piping data to the PEs downstream, or the array starves. This register-to-register chain *is* the systolic behavior.
- **One-cycle registered-input latency.** The multiplier reads the *registered* (previous-cycle) operands, not `a_in`/`b_in` directly. This one-cycle delay is inherent to a registered-input PE — it is the mechanism that produces the array's fill/drain latency, verified cycle-exact against the golden model, not a bug to optimize away.

---

## Verification

Two complementary tiers: a directed testbench proves the *specific* golden-model trace and the corner cases; a randomized testbench plus an independent Python checker scales the same comparison to 4,000 values over the full INT8 range.

| Tier | What it checks | Checks | Result |
|---|---|---|---|
| Directed — `tb_pe.sv` | Golden-model PE00 trace + corner cases | 11 | ✅ all pass |
| Randomized — `tb_pe_random.sv` | 500 × 8-term MAC sequences, full INT8 range | 4,000 logged | ✅ generated |
| Cross-check — `compare_pe_vs_golden.py` | Every logged accumulator value vs pure-Python arithmetic | 4,000 | ✅ **0 mismatches** |

### 1) Directed testbench — `tb_pe.sv`

TEST 1 drives the exact PE00 operand sequence from the Phase 2 golden-model run on `A = [[1,2],[3,4]]`, `B = [[5,6],[7,8]]` and expects the accumulator to hit **5**, then **19** (done), cycle by cycle. TEST 2 covers the corner cases:

| Corner case | Why it matters | Result |
|---|---|---|
| `(−128) × (−128) = 16,384` | Most-negative × most-negative — where naive sign handling breaks | ✅ |
| `127 × 127`, accumulated twice → 32,258 | Max positive product + running-sum correctness | ✅ |
| `en = 0` while `a_in`/`b_in` change underneath | Proves the enable gate freezes forwarding *and* accumulation | ✅ |
| `a_out`/`b_out` forwarding (`42`, `−17`) | The PE-to-PE mechanism the whole array depends on | ✅ |

<img width="1141" height="601" alt="Screenshot 2026-09-20 195734" src="https://github.com/user-attachments/assets/eb62b114-e957-4db7-a83e-4a0519044380" />


*Directed run: golden-model trace + corner cases — `ALL 11 CHECKS PASSED`.*

### 2) Randomized cross-check — `tb_pe_random.sv` + `compare_pe_vs_golden.py`

The randomized testbench drives **500 independent 8-term MAC sequences** (4,000 multiply-accumulates) with a fixed seed (`32'hC0FFEE`, so the trace is fully reproducible) and writes every operand plus **every intermediate accumulator value** — not just the final one — to `pe_random_trace.csv`:

<img width="723" height="72" alt="Screenshot 2026-09-20 201439" src="https://github.com/user-attachments/assets/78f3063f-5714-460c-9b5d-6aefd140f02d" />


*Randomized run: 500 trials × 8 terms written to `pe_random_trace.csv`.*

The Python checker then independently recomputes the running sum for every `(trial, term)` row using plain Python integer arithmetic (arbitrary precision — a genuinely independent reference) and diffs all 4,000 values:

<img width="932" height="113" alt="Screenshot 2026-09-20 201604" src="https://github.com/user-attachments/assets/fc097a4e-6cb2-409f-8443-9fefb1e026f3" />


*Cross-check result: RTL matches independent Python arithmetic exactly.*

### Trace data — `pe_random_trace.csv`

Sample (trial 0 — every row's `acc_after` is the running sum `Σ a×b` up to that term):

| trial | term_idx | a | b | acc_after |
|---|---|---|---|---|
| 0 | 0 | −50 | 45 | −2,250 |
| 0 | 1 | −29 | 3 | −2,337 |
| 0 | 2 | −9 | 58 | −2,859 |
| 0 | 3 | −124 | 48 | −8,811 |
| 0 | 4 | −126 | −123 | 6,687 |
| 0 | 5 | −8 | 20 | 6,527 |
| 0 | 6 | 110 | −10 | 5,427 |
| 0 | 7 | 46 | −8 | 5,059 |

The full 4,000-row trace ships in this folder. Coverage statistics across the whole file:

| Metric | Value |
|---|---|
| Trials / terms | 500 trials × 8 terms = 4,000 MAC results (8 terms = max planned array size N) |
| Operand coverage | **All 256 INT8 values appear on both `a` and `b`** (range −128…127, both signs covered organically) |
| Accumulator values observed | −51,297 … +57,859 (max magnitude 57,859, vs the 131,072 worst-case bound) |

---

## How to run


### 1. Directed testbench — self-checking, prints PASS/FAIL per check
iverilog -g2012 -o sim_pe pe.sv tb_pe.sv && vvp sim_pe

### 2. Randomized testbench — writes pe_random_trace.csv into the current directory
iverilog -g2012 -o sim_pe_random pe.sv tb_pe_random.sv && vvp sim_pe_random

### 3. Independent Python cross-check — exit code 0 = pass (CI-friendly)
python3 compare_pe_vs_golden.py pe_random_trace.csv


---
