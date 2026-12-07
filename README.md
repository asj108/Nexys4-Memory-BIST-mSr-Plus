# Memory BIST with March mSR+ on the Nexys 4 DDR

[![Simulation](https://github.com/asj108/Nexys4-Memory-BIST-mSr-Plus/actions/workflows/simulate.yml/badge.svg)](https://github.com/asj108/Nexys4-Memory-BIST-mSr-Plus/actions/workflows/simulate.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A synthesizable Verilog **RTL-BIST IP core** for SRAM testing, implemented on a Digilent **Nexys 4 DDR** (Xilinx Artix-7 XC7A100T).
It runs the **March mSR+** algorithm and 8 classic March algorithms against a **fault-injectable 256 × 32-bit SRAM** that models 10 memory fault types, and shows the results live on the board's LEDs and 7-segment display.

This is my RTL implementation of the architecture and algorithm proposed in:

> M.-Y. Lin, W.-K. Chiang and C.-H. Wang, "Enhancing Memory BIST With an Optimized RTL-BIST IP Core: A Low-Power, High-Fault-Coverage Approach," *IEEE Transactions on Very Large Scale Integration (VLSI) Systems*, vol. 33, no. 9, Sept. 2025. doi: [10.1109/TVLSI.2025.3581296](https://doi.org/10.1109/TVLSI.2025.3581296)

## Features
- **9 March algorithms**, selectable at run time: March A, March B, March C-, MATS++, March XR, March X+, March AZ2, March mSR, and the proposed **March mSR+ (22N)**.
- **Hierarchical BIST core**, structured like the paper's architecture: controller FSM, test-mode control, up/down address generator, 32-bit pattern generator, data comparator, fault logger, status monitor and pass/fail indicator.
- **Fault-injectable SRAM** (256 × 32) with 10 fault models: stuck-at (SAF), transition (TF), coupling faults (CFid, CFin, CFtr, CFwd, CFdrd), read-disturb (RDF/DRDF), incorrect-read (IRF) and write-disturb (WDF).
- **Normal / BIST mode multiplexer**, so the SRAM can also be read and written by hand.
- **Board demo:** switches pick the algorithm and fault; a slow-clock mode lets you watch the March elements and addresses step by step.

## Repository layout
```
.
├── rtl/
│   ├── rtl_bist_ip_core.v       # RTL_BIST_IP_Core and its 8 sub-modules, all 9 March algorithms
│   ├── sram_fault_injectable.v  # Fault_Injectable_SRAM, BIST_SRAM_System_Top (BIST/normal mux)
│   └── nexys4_ddr_bist_top.v    # Board top: clocks, switches, LEDs, 8-digit 7-segment display
├── tb/
│   └── march_bist_tb.v          # Testbench (top module: march_tb)
├── constraints/
│   └── nexys4_ddr_bist.xdc      # Nexys 4 DDR pin and clock constraints
├── scripts/
│   └── check_sim.py             # Checks the measured results in the simulation log
├── results/
│   ├── simulation.log           # Full testbench output
│   └── vivado/                  # Utilization, timing and power reports (Vivado 2018.3)
└── .github/workflows/
    └── simulate.yml             # Runs the testbench and checker on every push and pull request
```

## Simulation results
The testbench runs every algorithm against the SRAM model at N = 256 words. These results are **measured**, and the checker script verifies them automatically on every push.

**Fault-free SRAM:** every algorithm passes in exactly *k·N + 2* clock cycles, matching its March complexity.

| Algorithm | Complexity | Cycles |
|---|---|---|
| MATS++ | 6N | 1,538 |
| March A / March C- | 10N | 2,562 |
| March mSR | 13N | 3,330 |
| March XR / March AZ2 | 14N | 3,586 |
| March X+ | 16N | 4,098 |
| March B | 17N | 4,354 |
| **March mSR+** | **22N** | **5,634** |

**March mSR+ with injected faults:** all 10 fault models are detected.

| Fault model | Errors logged | First failing address |
|---|---|---|
| SAF | 12 | 0x010 |
| TF | 12 | 0x007 |
| CFid | 14 | 0x007 |
| CFdrd & CFrd | 16 | 0x010 |
| CFin | 15 | 0x008 |
| RDF & DRDF | 12 | 0x008 |
| IRF | 24 | 0x00A |
| CFtr | 40 | 0x005 |
| CFwd | 8 | 0x026 |
| WDF | 9 | 0x00A |

**Dynamic coupling faults:** March A, March B, March C- and MATS++ **miss** both CFdrd and CFwd. March mSR detects CFdrd but not CFwd. **March mSR+ detects both.**

The log ends with a 9-algorithm fault-coverage matrix over 36 fault primitives (March mSR+: 32/36, 88.89%). That matrix is **reference data from the paper's Table VIII / Fig. 24**, printed for comparison. The simulation doesn't compute it.

## FPGA implementation (Vivado 2018.3, XC7A100T-1CSG324)

| Resource | Used | Available | Utilization |
|---|---|---|---|
| Slice LUTs | 11,084 | 63,400 | 17.48% |
| Slice registers | 8,387 | 126,800 | 6.61% |
| Block RAM | 0 | 135 | 0% |
| Bonded I/O | 55 | 210 | 26.19% |

The SRAM model is built from LUTs and flip-flops, not Block RAM, because the fault-injection logic needs to see and modify individual cells. Vivado estimates total on-chip power at **0.264 W** (0.167 W dynamic). See [Known limitations](#known-limitations) for what the timing report covers.

## Running it

### Simulation with Icarus Verilog
```sh
iverilog -g2012 -o sim.vvp rtl/rtl_bist_ip_core.v rtl/sram_fault_injectable.v tb/march_bist_tb.v
vvp -n sim.vvp | tee results/simulation.log
python3 scripts/check_sim.py results/simulation.log
```

### Vivado
1. Create an RTL project for part **xc7a100tcsg324-1** (Nexys 4 DDR).
2. Add the three files in `rtl/` as design sources and `constraints/nexys4_ddr_bist.xdc` as constraints. `nexys4_ddr_bist_top` is the top module.
3. Add `tb/march_bist_tb.v` as a simulation source (top: `march_tb`) and run behavioral simulation. The results appear in the Tcl console.
4. Run synthesis, implementation and bitstream generation, then program the board. A ready-made bitstream is attached to the [v1.0 release](https://github.com/asj108/Nexys4-Memory-BIST-mSr-Plus/releases).

### Board controls

| Control | Function |
|---|---|
| `SW[3:0]` | Algorithm: 0 March A, 1 March B, 2 March C-, 3 MATS++, 4 March XR, 5 March X+, 6 March AZ2, 7 March mSR, **8 March mSR+** |
| `SW[7:4]` | Fault model: 0 none, 1 SAF, 2 TF, 3 CFid, 4 CFdrd, 5 CFin, 6 RDF/DRDF, 7 IRF, 8 CFtr, 9 CFwd, 10 WDF |
| `SW[8]` | 1 = BIST mode, 0 = normal SRAM mode |
| `SW[9]` | 1 = slow demo clock (about 24 Hz), 0 = full-speed 50 MHz BIST clock |
| `SW[15:10]` | Address/data input in normal mode |
| `BTNU` | Start the BIST run |
| `BTND` | Manual write (normal mode) |
| `BTNC` / `CPU_RESETN` | Reset |

| Output | Shows |
|---|---|
| 7-segment, digits 7 → 0 | Algorithm · fault model · March state (S0–S12) · status (`P` pass, `F` fail, `r` running, `-` idle) · error count (2 digits) · failing/current address (2 digits) |
| `LED[7:0]` | Current/failing address (BIST mode) or read data (normal mode) |
| `LED[11:8]` | March element state |
| `LED[12..15]` | Write enable · test done · fail · pass |
| RGB `LED16` green / `LED17` red | PASS / FAIL |

## Known limitations
- **The BIST clock isn't timing-constrained.** The 50 MHz BIST clock and the slow demo clock are made in logic (a toggling flip-flop and a counter bit, chosen by `SW[9]`), and the constraints only define the 100 MHz input clock. Vivado therefore reports about 8,360 registers as unclocked. The timing summary (WNS +7.3 ns) covers only the 100 MHz clock-divider and display logic, not the BIST core. A proper fix is to generate the 50 MHz clock with an MMCM (Clocking Wizard), or to add `create_generated_clock` constraints and use a clock enable for the slow mode.
- **Testbench pass/fail:** the testbench prints its results but doesn't compare them against expected values. `scripts/check_sim.py` does that instead. The "ALL SIMULATIONS COMPLETED SUCCESSFULLY" line always prints at the end.
- **Label width:** `run_bist_case` stores the case name in 200 bits (25 characters), so longer labels lose their first letter in the log (for example "ig. 12"). Widening `case_name` to `[8*32-1:0]` fixes it.

## License
My implementation is released under the [MIT License](LICENSE). The March mSR+ algorithm and the BIST architecture are from the paper cited above. Please cite it if you use this work.
