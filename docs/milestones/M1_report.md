# Milestone 1 report: RTL baseline

```text
Milestone:        0 (spec, decisions, toolchain record) + 1 (RTL baseline)
Commit:           none yet (repository not initialised; see "Next step")
Files added:      rtl/{bridge_pkg,apb_decoder,axi_apb_bridge}.sv
                  dv/assertions/bridge_sva.sv
                  dv/tb/{tb_top,apb_target_model}.sv
                  lint/waivers.vlt, Makefile, tools/mutation_sanity.sh
                  docs/{design_spec,verification_plan,toolchain}.md
                  docs/decisions/decisions.md, KNOWN_LIMITATIONS.md, .gitignore
Simulator:        Verilator 5.020 (Debian 5.020-1), Ubuntu 24.04 x86_64
Commands run:     make lint
                  make rtl-smoke SEED=1
                  make regress-seeds NTXN=1000      (seeds 1..10)
                  tools/mutation_sanity.sh 1
```

## Actual results (observed)

| Command | Result |
|---|---|
| `make lint` (Verilator `-Wall`) | 0 warnings. 2 scoped waivers with written reasons (`lint/waivers.vlt`) |
| `make rtl-smoke SEED=1` | 16/16 test groups PASS, 1925 checks, 0 errors, 497 APB transfers, 5658 cycles |
| `make regress-seeds NTXN=1000` | seeds 1–10 all PASS. Per seed: 3803–3887 checks, 962–1001 APB transfers, 0 errors |
| `tools/mutation_sanity.sh 1` (12 hand mutants) | 12 killed, 0 survived, 0 invalid, after the T023 fix below |

Mutant detections (seed 1):

| ID | Defect | Detected by |
|---|---|---|
| M01 | AWREADY gated by WVALID | T001 READY check (incidental; a dedicated AW-only check is wanted in UVM) |
| M05 | target select swapped | scoreboard: APB `PSEL` mismatch (T002) |
| M06 | write decode error never retired | watchdog timeout (T013) |
| M09 | `PSTRB` forced to `4'hF` | scoreboard: strobe mismatch (T015) |
| M10 | `PENABLE` in setup | SVA `a_apb_access_from_setup` |
| M13 | complete without `PREADY` | scoreboard: wrong read data (T010) |
| M14 | read `PSLVERR` ignored | scoreboard: RRESP (T013) |
| M15 | write `PSLVERR` ignored | scoreboard: BRESP (T013) |
| M17 | BRESP toggles while stalled | SVA `a_axi_b_stable` |
| M19 | BVALID not cleared by reset | T029 stale-response check |
| M20 | arbiter always prefers write | T023 round-robin winner check (**survived the first version**, see below) |
| M23 | `PPROT` forced to 0 | scoreboard: PROT mismatch (T031) |

**Finding:** M20 survived the first T023/T024. See KNOWN_LIMITATIONS.md, "Verification findings". T023 was strengthened (primed reps plus a winner prediction from observed APB history); M20 is now killed and the baseline RTL still passes.

## Acceptance (README Milestone 1 gate)
- [x] Synthesizable-style RTL (`always_ff`/`always_comb`, enum FSM, no latches per Verilator). **Not yet run through a synthesis tool.**
- [x] Address decoder, APB target simulation model, lint and compile scripts
- [x] Basic mapped reads/writes pass; no unexplained lint warnings
- [ ] Owner review of `Proposed` decisions DEC-002/003/004/005/010/011 (these change externally visible behaviour)

## Known issues
- Verilator 5.020 can't run UVM, so the simulator selection gate (README §13.1) is still open.
- Each mutant recompiles the whole bench (~2 min on a 2-core machine).

## Next step
1. Owner reviews the decisions.
2. Pick the UVM simulator and run the §13.1 spike.
3. `git init`, commit the M0/M1 work as `v0.2-rtl`.
4. Optional: Yosys synthesis check (`read_verilog -sv; synth`) to back the "synthesizable" claim.
