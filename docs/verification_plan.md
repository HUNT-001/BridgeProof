# Verification plan (Milestone 1 scope)

The Milestone 1 bench is `dv/tb/tb_top.sv`: a self-checking, non-UVM SystemVerilog TB with an independent reference model, two independent APB target models (`dv/tb/apb_target_model.sv`), an APB transfer monitor, and the SVA in `dv/assertions/bridge_sva.sv` bound to the DUT. The UVM environment (Milestone 2+) replaces the stimulus/checking but keeps the requirement IDs below.

## Checks applied to every transaction (`do_write` / `do_read`)
- Expected response from the reference decode (range compare, independent of `apb_decoder`) and the target error config → REQ-RSP-001, REQ-MAP-003/004
- Mapped: exactly one APB transfer with the right `PSEL`, `PADDR`, `PWRITE`, `PWDATA`, `PSTRB`, `PPROT` → REQ-MAP-002, REQ-APB-006/008, REQ-AXI-009
- Decode error: zero APB transfers → REQ-MAP-003/004
- Reads: `RDATA` == reference memory → REQ-APB-005
- Writes with `OKAY`: reference memory updated per byte lane

## Directed matrix → implementation

| Test | README IDs | REQ | Smoke-TB task |
|---|---|---|---|
| T001 | T001 | RST-001, APB-007 | `t001_reset_idle` |
| T002_005 | T002–T005 | MAP-001/002 | `t002_005_basic` |
| T006_009 | T006–T009 | AXI-001/003/004 | `t006_009_aw_w_order` (gap 3 and 25, both orders, same cycle) |
| T010_012 | T010–T012 | APB-001/003/004 | `t010_012_wait_states` (0–7 waits, both targets) |
| T013_014 | T013–T014 | AXI-005/007 | `t013_014_backpressure` (OKAY, SLVERR and DECERR under stall) |
| T015_016 | T015–T016 | APB-006, DEC-003 | `t015_016_strobes` (single lanes, pairs, partial, full, zero) |
| T017_018 | T017–T018 | RSP-001 | `t017_018_slverr` (both targets, failed write doesn't update) |
| T019_022 | T019–T022 | MAP-003/004 | `t019_022_decerr` |
| T031 | (new) | APB-008 | `t_pprot` (all 8 PROT values, read and write) |
| T023 | T023 | ARB-001/002 | `t023_rw_pending_together` |
| T024 | T024 | ARB-005 | `t024_contention_fairness` (strict alternation check) |
| T025_026 | T025–T026 | AXI-006/008 | `t025_026_back_to_back` |
| T027 | T027 | RST-002 | `t_reset_mid_apb(0)` |
| T028 | T028 | RST-002 | `t_reset_mid_apb(1)` |
| T029 | T029 | RST-003 | `t029_reset_in_resp_stall` (B and R) |
| T030 | T030 | all | `t030_random_smoke` (seeded, 400 txns default) |

## Assertions (bound, active in every test)
See `dv/assertions/bridge_sva.sv`: PSEL one-hot0, PENABLE⇒PSEL, setup⇒access, access-from-setup, stability in wait and across setup→access, PSTRB=0 on reads, B/R stability, no EXOKAY, no APB write before AW&W, legal FSM. Cover properties show that wait states, back-pressure, APB reads and APB writes all occur.

## Not covered yet
Functional covergroups, code coverage, bounded-fairness property, and AW/W stability (a manager-side property, which belongs in the UVM agent). Planned for Milestones 2–4.
