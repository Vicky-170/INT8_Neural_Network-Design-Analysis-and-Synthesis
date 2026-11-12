# INT8 Neural Network Accelerator using Systolic Array

In this project , we focused on the design and implementation of an **INT8 Neural Network Accelerator using Systolic Array**, developed through a complete RTL-to-ASIC implementation workflow using open-source tools.

In this project we began with studying the fundamentals of INT8 arithmetic, multiply-accumulate (MAC) operations, quantization, and systolic-array dataflow. We developed a  Python-based golden model  to establish a reference for matrix multiplication and cycle-by-cycle behavior. This model ensures the development and verification of the hardware architecture.

This accelerator uses an output-stationary dataflow, in which each processing element (PE) locally accumulates the partial results for one output matrix element while operands propagate through the array. A single processing-element design was extended into a parameterized (N x N) systolic array, with functional verification performed using SystemVerilog testbenches and comparisons against independent NumPy reference calculations.

The hardware development progressed through individual processing-element design, a 2×2 array, and a parameterized array evaluated at multiple sizes. The RTL was subsequently synthesized using Yosys to examine hardware resource requirements, register counts, and logic depth.

In the end, we explores ASIC physical implementation using open-source EDA tools, targeting the SkyWater SKY130 High-Density (HD) standard-cell library. This phase includes physical-design flow configuration, implementation stages, timing analysis, and examination of physical-design reports using OpenROAD-based tools.

Through this project we learns about digital hardware architecture, numerical computation, RTL development, functional verification, logic synthesis, and ASIC physical-design.

---

## Architecture

The project implements a parameterized, output-stationary INT8 systolic array designed for efficient matrix multiplication. The architecture consists of interconnected Processing Elements, where each PE performs signed 8-bit multiplication and accumulates the result in a 32-bit register. Input operands propagate horizontally and vertically across the array, while each PE locally stores the partial sum corresponding to its output matrix element. The design uses a single reusable PE module and a parameterized (NxN) array structure, supporting different array configurations. A lightweight controller manages operand feeding, data skewing, accumulator clearing, and computation completion. The architecture is designed to provide structured parallel computation with localized accumulation and predictable cycle-based operation.

---

## Python/Golden Model


By the time we developed complex modules using SystemVerilog, we need a fast, trustworthy "ground truth" to compare RTL simulation waveforms against. Building that reference usign *Python* is standard practice in real accelerator teams — it’s far cheaper to finf a timing/indexing bug here rather than writing/stimulating a testbench and analyzing the waveform & wondering it where goes wrong. 

---

## Processing Model [PE]

The PE multiplies its two current INT8 operands, adds the product into a running accumulator, and forwards both operands to its neighbors — once per clock cycle.
Each PE consists of the following signals:

| Signal | Port | Width | Purpose |
|---|---|---|---|
| `clk` | input | 1 | clock |
| `rst_n` | input | 1 | asynchronous active-low reset |
| `en` | input | 1 | enable: gates both operand forwarding and accumulation |
| `clear_acc` | input | 1 | synchronous accumulator clear (start of a new matmul) |
| `a_in`, `b_in` | input | 8, signed | operands from left / above |
| `a_out`, `b_out` | output | 8, signed | registered operands forwarded right / down |
| `acc_out` | output | 32, signed | running / final dot product |

---

## Example

A = {[1, 2], [3, 4]}, B = {[5, 6], [7, 8]} ----> C = {[19, 22], [43, 50]}. 

| Cycle | PE00 | PE01 | PE10 | PE11 |
|---|---|---|---|---|
| 0 | 5 | 0 | 0 | 0 |
| 1 | 19 | 6 | 15 | 0 |
| 2 | 19 | 22 | 43 | 18 |
| 3 | 19 | 22 | 43 | 50 |

PE00, the nearest PE from both edges, finishes first.
PE11, the farthest PE from both edges, finishes last.

---

## Results

### Verification

| Design | Directed tests | Randomized tests |
|---|---|---|
| single PE | 11 / 11 checks | 4,000 / 4,000 MAC results (500 trials × 8 terms) |
| 2×2 array | 53 / 53 checks | 300 / 300 matrix multiplies |
| N×N array | 120 / 120 checks | 600 / 600 matrix multiplies |

### Synthesis (Yosys)

| Module | Cells | Flip-flops | PE critical path  |
|---|---|---|---|
| 1 PE | 837 | 48 | 67 |
| 2×2 array | 3503 | 198 | 67 |
| N×N array | 14538 | 778 | 69 |

