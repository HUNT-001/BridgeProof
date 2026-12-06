# Toolchain record

## Validated (Milestone 1)

| Tool | Version | Used for | Status |
|---|---|---|---|
| Verilator | 5.020 (Ubuntu 24.04 `verilator` package) | lint, `--binary --timing --assert` smoke sim | Validated for lint + non-UVM SV smoke TB + the SVA in `dv/assertions` |
| GNU Make | 4.x | command interface | Validated |
| Python | 3.10+ | tooling (later milestones) | Not used yet |

Install on Ubuntu 24.04 or WSL2: `sudo apt install verilator make`.

### Verilator 5.020 limitations seen so far
- `default disable iff` isn't supported, so every property names its clock and reset through `` `BP_PROP``.
- **UVM isn't supported in 5.020.** Upstream UVM support arrived in later 5.x releases and is still partial. Verilator is **not** declared as the UVM regression engine (README §13.1).

## Not yet selected: UVM simulator

The simulator selection gate (README §13.1) is still open. Candidates:

| Candidate | Cost | Notes to verify in the spike |
|---|---|---|
| Questa – Intel FPGA Starter Edition | free (licence file) | Ships UVM. Check the per-design limits and whether functional coverage export is enabled. |
| Verilator ≥ 5.03x built from source + Accellera UVM 2017/2020 | free | UVM support is partial; constrained-random `randomize()` with `constraint` blocks and covergroups are the risky parts. |
| EDA Playground (Riviera-PRO / Questa) | free, web | Good for the spike, but runs aren't reproducible from CI. |
| Commercial (Xcelium/VCS/Riviera) via university licence | n/a | Best feature coverage if available. |

Spike steps: README §13.1 items 1–8. Results go in a compatibility matrix in this file.
