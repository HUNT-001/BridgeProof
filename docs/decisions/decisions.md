# Design decisions

Status `Proposed` = an externally visible choice the owner still has to accept (README §22).

| ID | Decision | Rationale | Status |
|---|---|---|---|
| DEC-001 | DUT uses flat ports; SV interfaces live only in the testbench. | Best tool portability (Verilator, Yosys, formal). | Accepted |
| DEC-002 | `xREADY = !slot_full` (register-only). AW slot and W slot both release on the cycle after B handshake; AR slot on the cycle after R handshake. | No combinational VALID→READY path. Slot ownership is the same for RTL, SVA and reference model. | Proposed |
| DEC-003 | A write with `WSTRB=0` is still forwarded to APB with `PSTRB=0` and gets `OKAY`. The target updates no bytes. | APB4 allows all-zero `PSTRB` on writes; forwarding is the transparent choice and is testable. | Proposed |
| DEC-004 | Unmapped/unaligned requests get `DECERR` as soon as the slot is complete, without arbitration, and don't change `pref`. | They don't use the shared APB resource, so they shouldn't cost the other direction its turn. | Proposed |
| DEC-005 | Write is preferred out of reset. The FSM returns to IDLE for one cycle between transfers. | Deterministic, simple arbiter. Throughput isn't a baseline goal. | Proposed |
| DEC-006 | All APB outputs are driven to 0 in IDLE. | Unambiguous idle state for assertions and waveforms. | Accepted |
| DEC-007 | `PPROT[2:0] = AxPROT[2:0]`. Bit 0 = privileged, bit 1 = non-secure, bit 2 = instruction, in both AXI and APB4. | The encodings match in IHI 0022 and IHI 0024. The bridge doesn't interpret protection. | Accepted, to re-check against the specs |
| DEC-008 | The smoke TB drives and samples on `negedge`; the DUT samples on `posedge`. | Avoids races in a non-UVM, non-clocking-block TB. UVM agents will use clocking blocks. | Accepted (TB only) |
| DEC-009 | APB target model memory is initialised at power-on only, not on `aresetn`. Contents = `{ID+1, (offset*0x10101)[27:0]}`. | Lets reset tests confirm that an aborted write never landed. | Accepted (TB only) |
| DEC-010 | `RDATA = 0` on `DECERR`. | Defined value instead of stale data. AXI leaves it unspecified. | Proposed |
| DEC-011 | No timeout on a half-received write (AW without W, or the reverse): the slot waits indefinitely. | AXI requires the manager to eventually send both. A timeout would be extra non-standard behaviour. | Proposed |
