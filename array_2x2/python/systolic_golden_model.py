"""


Cycle-accurate, output-stationary systolic array golden model.

This is a SOFTWARE simulation of the exact hardware behavior I will
implement in SystemVerilog in RTL coding. 
It is not just "compute A @ B" --
it explicitly models:

    - per-PE state (accumulator) at every clock cycle
    - the row/column staggering of inputs (row i delayed by i cycles,
      column j delayed by j cycles)
    - data forwarding between neighboring PEs via literal shift registers
      (A moves right one PE per cycle, B moves down one PE per cycle)
    - INT8 x INT8 -> INT32 accumulation (accumulator width is wide enough to never overflow for 
      the matrix sizes this project targets)
      

 The VERIFIED cycle count for this staggering
    scheme -- where both A and B are delayed by their own row/column
    index AND then must additionally propagate across the array to reach
    interior PEs -- is:

        total_cycles = 3N - 2

    For N=2 this is 4 cycles. This was verified two independent
    ways: (a) a literal shift-register simulation,
    and (b) brute-force cross-checking against numpy's integer matmul
    across N=2..8 with randomized inputs (see test_golden_model.py).
    
    WHY 3N-2 is correct matters:
        - the LAST element of the LAST row of A enters the array at
          cycle (N-1) [row stagger] and then has to shift right (N-1)
          more times to reach the rightmost column -- consuming (N-1)
          more cycles;
        - symmetrically for B's last element reaching the bottom row;
        - a PE needs to receive ALL N of its terms (k=0..N-1) before
          it's done, and the LAST term (k=N-1) for the bottom-right PE
          is the slowest one to arrive.
      Total = (N-1) [initial stagger] + (N-1) [propagate to far corner]
            + (N-1) [wait for the k=N-1 term specifically to be the one
                     that arrived] + 1 = 3N - 2.

Dataflow: OUTPUT STATIONARY 
"""

import numpy as np
from dataclasses import dataclass
from typing import List, Optional


@dataclass
class PEState:
    """Snapshot of one PE's registers at a single clock cycle."""
    row: int
    col: int
    a_reg: Optional[int] = None     # A operand currently held by this PE
    b_reg: Optional[int] = None     # B operand currently held by this PE
    acc: int = 0                    # running accumulator (INT32)
    mac_fired: bool = False         # did a real MAC happen this cycle (vs idle)?
    done: bool = False              # has this PE received all N of its terms?


class SystolicArrayOS:
    """
    N x N output-stationary systolic array, INT8 operands, INT32 accumulation.

    PE(row, col) is permanently responsible for output C[row][col] and
    accumulates it over N cycles of useful MACs (plus fill/propagation
    latency for the operands to arrive from the edges).

    Implementation note: operand movement is modeled as LITERAL shift
    registers (each PE's a_reg is either a fresh edge input, or the
    previous cycle's a_reg from its left neighbor -- and likewise for
    b_reg from the neighbor above). This is deliberately the most
    literal, least "clever," least error-prone way to model it: it is
    a direct, cycle-by-cycle translation of what the RTL shift-register
    chain will actually do.
    """

    def __init__(self, n: int):
        self.n = n
        self.grid: List[List[PEState]] = [
            [PEState(row=r, col=c) for c in range(n)] for r in range(n)
        ]
        self.cycle_log = []  # list of (cycle_index, list[PEState snapshot])

    def _edge_a(self, A: np.ndarray, row: int, cycle: int):
        """Value entering PE(row, 0) from the left edge at this cycle, or None."""
        k = cycle - row
        if 0 <= k < self.n:
            return int(A[row, k])
        return None

    def _edge_b(self, B: np.ndarray, col: int, cycle: int):
        """Value entering PE(0, col) from the top edge at this cycle, or None."""
        k = cycle - col
        if 0 <= k < self.n:
            return int(B[k, col])
        return None

    def _snapshot(self, cycle: int):
        snap = []
        for r in range(self.n):
            for c in range(self.n):
                pe = self.grid[r][c]
                snap.append(PEState(
                    row=r, col=c, a_reg=pe.a_reg, b_reg=pe.b_reg,
                    acc=int(pe.acc), mac_fired=pe.mac_fired, done=pe.done
                ))
        self.cycle_log.append((cycle, snap))

    def run(self, A: np.ndarray, B: np.ndarray, verbose: bool = False):
        """
        Run the array on INT8 matrices A (N x N) and B (N x N).

        A and B must already be quantized to INT8 -- this class performs
        no quantization itself (see quant_utils.py / int8_pipeline.py).
        This mirrors the real hardware boundary: the array consumes raw
        INT8 codes; it has no notion of scale or zero-point.

        Returns:
            C_int32: (N, N) numpy array of INT32 accumulated results
            total_cycles: total simulated clock cycles (verified 3N - 2)
        """
        n = self.n
        assert A.shape == (n, n) and B.shape == (n, n), \
            f"Expected {n}x{n} matrices, got A={A.shape}, B={B.shape}"
        assert A.dtype == np.int8 and B.dtype == np.int8, \
            "Golden model expects pre-quantized INT8 inputs -- see int8_pipeline.py"

        terms_done = [[0 for _ in range(n)] for _ in range(n)]
        cycle = 0

        while True:
            # --- Shift step: compute this cycle's a_reg/b_reg for every PE ---
            # Column 0 / row 0 pull fresh values from the edges; every other
            # PE inherits its neighbor's PREVIOUS-cycle register value.
            new_a = [[None] * n for _ in range(n)]
            new_b = [[None] * n for _ in range(n)]
            for r in range(n):
                for c in range(n):
                    if c == 0:
                        new_a[r][c] = self._edge_a(A, r, cycle)
                    else:
                        new_a[r][c] = self.grid[r][c - 1].a_reg
                    if r == 0:
                        new_b[r][c] = self._edge_b(B, c, cycle)
                    else:
                        new_b[r][c] = self.grid[r - 1][c].b_reg

            for r in range(n):
                for c in range(n):
                    self.grid[r][c].a_reg = new_a[r][c]
                    self.grid[r][c].b_reg = new_b[r][c]
                    self.grid[r][c].mac_fired = False

            # --- MAC step: any PE with both operands present (and not yet
            # done with all N of its terms) does one MAC this cycle ---
            for r in range(n):
                for c in range(n):
                    pe = self.grid[r][c]
                    if pe.a_reg is not None and pe.b_reg is not None \
                            and terms_done[r][c] < n:
                        pe.acc += int(pe.a_reg) * int(pe.b_reg)  # INT8*INT8 -> INT32 acc
                        pe.mac_fired = True
                        terms_done[r][c] += 1
                        if terms_done[r][c] == n:
                            pe.done = True

            self._snapshot(cycle)
            if verbose:
                self._print_cycle(cycle)

            cycle += 1
            if all(terms_done[r][c] == n for r in range(n) for c in range(n)):
                break
            # Safety valve -- should never trigger if staggering logic is correct.
            if cycle > 6 * n + 4:
                raise RuntimeError(
                    f"Array did not complete after {cycle} cycles for N={n} -- "
                    f"staggering/forwarding logic likely has a bug."
                )

        total_cycles = cycle  # number of cycles executed = final cycle index + 1
        C_int32 = np.array(
            [[self.grid[r][c].acc for c in range(n)] for r in range(n)],
            dtype=np.int32
        )
        return C_int32, total_cycles

    def _print_cycle(self, cycle: int):
        print(f"\n--- Cycle {cycle} ---")
        for r in range(self.n):
            row_strs = []
            for c in range(self.n):
                pe = self.grid[r][c]
                a = pe.a_reg if pe.a_reg is not None else "."
                b = pe.b_reg if pe.b_reg is not None else "."
                mark = "*" if pe.mac_fired else " "
                row_strs.append(f"PE{r}{c}[a={a},b={b},acc={pe.acc}{mark}]")
            print("  " + "  ".join(row_strs))

