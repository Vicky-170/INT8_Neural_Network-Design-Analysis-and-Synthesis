"""
array_2x2_golden_model.py
---------------------------
"""

import sys
import os
import numpy as np

# Reuse the verified Phase 2 golden model engine directly.
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "phase2"))
from systolic_golden_model import SystolicArrayOS  # noqa: E402


class Array2x2GoldenModel:
    """
    Cycle-accurate model of the array_2x2.sv interface:
        - call load(A, B) to begin a new matrix multiply (models a `start` pulse)
        - call step() once per clock cycle to advance
        - read .c00/.c01/.c10/.c11 and .done after each step()

    This lets a testbench-style driver in Python exercise the EXACT same
    cycle-by-cycle protocol the RTL simulation will exercise, rather than
    just calling a black-box "compute the answer" function.
    """

    def __init__(self):
        self.n = 2
        self._engine = None
        self._cycle_log = None
        self._current_cycle = -1
        self.c00 = self.c01 = self.c10 = self.c11 = 0
        self.done = False

    def load(self, A: np.ndarray, B: np.ndarray):
        """Models the effect of a `start` pulse: begin a new matrix multiply."""
        assert A.shape == (2, 2) and B.shape == (2, 2)
        assert A.dtype == np.int8 and B.dtype == np.int8
        engine = SystolicArrayOS(2)
        _, total_cycles = engine.run(A, B, verbose=False)
        self._cycle_log = dict(engine.cycle_log)  # cycle_idx -> list[PEState]
        self._total_cycles = total_cycles
        self._current_cycle = -1
        self.done = False
        self.c00 = self.c01 = self.c10 = self.c11 = 0

    def step(self):
        """
        Advance one clock cycle and update output ports, mirroring what
        the RTL's registered outputs would show after that cycle's edge.
        """
        self._current_cycle += 1
        if self._current_cycle >= len(self._cycle_log):
            # Already finished; hold final values (matches RTL holding
            # accumulator values once done, per the frozen spec).
            return
        snap = self._cycle_log[self._current_cycle]
        by_pos = {(pe.row, pe.col): pe for pe in snap}
        self.c00 = by_pos[(0, 0)].acc
        self.c01 = by_pos[(0, 1)].acc
        self.c10 = by_pos[(1, 0)].acc
        self.c11 = by_pos[(1, 1)].acc
        # done asserted once we've completed the LAST cycle needed
        # (matches the frozen spec: done = array-level completion, all
        # 4 PEs finished, which for 2x2 is cycle index total_cycles-1)
        self.done = (self._current_cycle == self._total_cycles - 1)

    def run_to_completion(self, A: np.ndarray, B: np.ndarray, max_cycles: int = 20):
        """
        Convenience: load + step until done, returning the full per-cycle
        trace of (c00, c01, c10, c11, done) -- directly comparable to an
        RTL simulation's captured waveform values.
        """
        self.load(A, B)
        trace = []
        for _ in range(max_cycles):
            self.step()
            trace.append((self.c00, self.c01, self.c10, self.c11, self.done))
            if self.done:
                break
        return trace


def compute_expected(A: np.ndarray, B: np.ndarray) -> np.ndarray:
    """Pure numerical reference, independent of cycle-level modeling --
    used as a second, even-more-independent correctness check."""
    return A.astype(np.int32) @ B.astype(np.int32)

