"""
inspect_waveform.py
---------------------
"""

import re
import sys
from collections import defaultdict


def parse_vcd(path: str):
    """
    Returns:
        id_to_name: {vcd_id: "scope.signal"} for every $var
        changes: sorted list of (time, vcd_id, value_str)
    """
    id_to_name = {}
    scope_stack = []
    changes = []
    current_time = 0

    var_re = re.compile(r"\$var\s+\w+\s+(\d+)\s+(\S+)\s+(\S+)")
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line.startswith("$scope"):
                parts = line.split()
                scope_stack.append(parts[2])
            elif line.startswith("$upscope"):
                scope_stack.pop()
            elif line.startswith("$var"):
                m = var_re.match(line)
                if m:
                    width, vcd_id, name = m.groups()
                    full_name = ".".join(scope_stack + [name])
                    id_to_name[vcd_id] = full_name
            elif line.startswith("#"):
                current_time = int(line[1:])
            elif line.startswith("b"):
                # binary vector change: b<value> <id>
                val, vcd_id = line[1:].split()
                changes.append((current_time, vcd_id, val))
            elif line and line[0] in "01xXzZ":
                # scalar change: <value><id> (no space)
                val, vcd_id = line[0], line[1:]
                changes.append((current_time, vcd_id, val))
    return id_to_name, changes


def to_signed_int(bitstr: str, width: int) -> int:
    if "x" in bitstr.lower() or "z" in bitstr.lower():
        return None
    val = int(bitstr, 2) if bitstr else 0
    if val >= (1 << (width - 1)):
        val -= (1 << width)
    return val


def main(vcd_path: str = "array_2x2_waveform.vcd"):
    id_to_name, changes = parse_vcd(vcd_path)

    # Signals of interest: each PE's a_reg, b_reg, acc_reg, plus clk for
    # edge alignment, plus the array's own c00/c01/c10/c11/done ports.
    targets = {}
    for vcd_id, name in id_to_name.items():
        if re.search(r"\.pe(00|01|10|11)\.(a_reg|b_reg|acc_reg)$", name):
            targets[vcd_id] = name
        if name in ("tb_array_waveform.clk",):
            targets[vcd_id] = name

    # Reconstruct value-over-time per target signal.
    values_at = defaultdict(dict)  # signal_name -> {time: value}
    widths = {"a_reg": 8, "b_reg": 8, "acc_reg": 32}

    for t, vcd_id, val in changes:
        if vcd_id in targets:
            name = targets[vcd_id]
            values_at[name][t] = val

    clk_id_name = None
    clk_vcd_id = None
    for vcd_id, name in id_to_name.items():
        if name.endswith(".clk"):
            clk_vcd_id = vcd_id
            clk_id_name = name
            break
    clk_rising_times = sorted(
        t for t, v_id, v in changes if v_id == clk_vcd_id and v == "1"
    )

    print(f"Parsed {len(changes)} total signal changes from {vcd_path}.")
    print(f"Found {len(clk_rising_times)} rising clock edges.")
    print()
    print("Per-PE internal register state at each rising clock edge")
    print("(reconstructed directly from the VCD -- this is REAL simulator")
    print(" output, not re-derived from the RTL source or golden model):")
    print()

    pe_names = ["pe00", "pe01", "pe10", "pe11"]
    reg_names = ["a_reg", "b_reg", "acc_reg"]

    # Build lookup: for a given pe/reg, the sorted list of (time, value)
    # so we can find "value in effect at or before time t".
    def value_at_or_before(signal_name, t):
        history = values_at.get(signal_name, {})
        applicable = [(tt, v) for tt, v in history.items() if tt <= t]
        if not applicable:
            return None
        applicable.sort()
        return applicable[-1][1]

    header = "Edge  " + "  ".join(
        f"{pe}(a,b,acc)" for pe in pe_names
    )
    print(header)
    for i, t in enumerate(clk_rising_times):
        row = [f"{i:>4}"]
        for pe in pe_names:
            a = to_signed_int(value_at_or_before(f"tb_array_waveform.dut.{pe}.a_reg", t) or "0", 8)
            b = to_signed_int(value_at_or_before(f"tb_array_waveform.dut.{pe}.b_reg", t) or "0", 8)
            acc = to_signed_int(value_at_or_before(f"tb_array_waveform.dut.{pe}.acc_reg", t) or "0", 32)
            row.append(f"({a},{b},{acc})")
        print("  ".join(row))

    return 0


if __name__ == "__main__":
    path = sys.argv[1] if len(sys.argv) > 1 else "array_2x2_waveform.vcd"
    sys.exit(main(path))

