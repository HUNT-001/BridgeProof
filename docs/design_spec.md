# BridgeProof design specification (baseline profile v0.1)

This is the implementation contract for `rtl/axi_apb_bridge.sv`. It refines the
project README and cannot override Arm IHI 0022 (AXI) or IHI 0024 (APB).
Design decisions referenced as `DEC-xxx` are in [decisions/decisions.md](decisions/decisions.md).

## 1. Profile

| Item | Value |
|---|---|
| Upstream | AXI4-Lite subordinate, 32-bit address, 32-bit data, `WSTRB[3:0]` |
| Downstream | APB4 requester, shared bus, `PSEL[1:0]`, per-target `PREADY/PRDATA/PSLVERR` |
| Clock / reset | One clock `aclk`; `aresetn` active-low, async assert, released synchronously by the environment |
| Outstanding | 1 write slot + 1 read slot; 1 APB transfer at a time |
| Arbitration | Round-robin read/write, write preferred out of reset |

## 2. Ports

| Port | Dir | Width | Notes |
|---|---|---|---|
| `s_aw{valid,ready,addr,prot}` | in/out/in/in | 1/1/32/3 | |
| `s_w{valid,ready,data,strb}` | in/out/in/in | 1/1/32/4 | |
| `s_b{valid,ready,resp}` | out/in/out | 1/1/2 | |
| `s_ar{valid,ready,addr,prot}` | in/out/in/in | 1/1/32/3 | |
| `s_r{valid,ready,data,resp}` | out/in/out/out | 1/1/32/2 | |
| `m_psel` | out | 2 | one-hot-or-zero |
| `m_penable, m_pwrite` | out | 1 | |
| `m_paddr, m_pwdata` | out | 32 | |
| `m_pstrb` | out | 4 | zero on reads |
| `m_pprot` | out | 3 | |
| `m_pready, m_pslverr` | in | 2 | indexed by target |
| `m_prdata` | in | 2 × 32 | unpacked array, indexed by target |

Flat ports, no SV interfaces on the DUT (DEC-001).

## 3. Requirements

### Address map
| ID | Requirement |
|---|---|
| REQ-MAP-001 | Target 0 = `0x0000_0000–0x0000_0FFF`, target 1 = `0x0000_1000–0x0000_1FFF`. Single source: `rtl/bridge_pkg.sv`. |
| REQ-MAP-002 | Aligned address inside a window is forwarded unchanged on `PADDR` to that target. |
| REQ-MAP-003 | Address outside both windows → `DECERR`, no APB transfer. |
| REQ-MAP-004 | `addr[1:0] != 0` → `DECERR`, no APB transfer. |
| REQ-MAP-005 | At most one `PSEL` bit asserted. |

### Responses
| ID | Requirement |
|---|---|
| REQ-RSP-001 | APB completion with `PSLVERR=0` → `OKAY`; with `PSLVERR=1` → `SLVERR`. Never `DECERR` for a target error. |
| REQ-RSP-002 | `EXOKAY` is never generated. |
| REQ-RSP-003 | `RDATA` is `0` for `DECERR` reads (DEC-010); for `SLVERR` reads it is the sampled `PRDATA`. |

### AXI channels
| ID | Requirement |
|---|---|
| REQ-AXI-001 | `AW` and `W` are accepted independently in any order or the same cycle. |
| REQ-AXI-002 | `AWREADY = !aw_slot_full`, `WREADY = !w_slot_full`, `ARREADY = !ar_slot_full`; READY has no combinational path from any input (DEC-002). |
| REQ-AXI-003 | Captured payload is held until the slot is released. |
| REQ-AXI-004 | No APB write until both `AW` and `W` are captured. |
| REQ-AXI-005 | `BVALID/BRESP` stable until `BREADY`. |
| REQ-AXI-006 | Write slot (AW and W) released the cycle after the B handshake; a new write is not accepted before then. |
| REQ-AXI-007 | `RVALID/RDATA/RRESP` stable until `RREADY`. |
| REQ-AXI-008 | Read slot released the cycle after the R handshake. |
| REQ-AXI-009 | Exactly one B per accepted write, one R per accepted read. |

### APB
| ID | Requirement |
|---|---|
| REQ-APB-001 | FSM `IDLE → SETUP → ACCESS → IDLE`; SETUP lasts one cycle; ACCESS lasts until selected `PREADY=1`. |
| REQ-APB-002 | `PENABLE` only with a `PSEL` bit set. |
| REQ-APB-003 | `PSEL, PADDR, PWRITE, PWDATA, PSTRB, PPROT` stable through wait states. |
| REQ-APB-004 | Same controls stable from SETUP into ACCESS. |
| REQ-APB-005 | `PRDATA`/`PSLVERR` are sampled only at the completion edge from the selected target. |
| REQ-APB-006 | `PSTRB = 0` for reads. `WSTRB` passes to `PSTRB` lane-for-lane on writes, including `4'b0000` (DEC-003). |
| REQ-APB-007 | In IDLE all APB outputs are 0 (DEC-006). |
| REQ-APB-008 | `PPROT = AxPROT` bit-for-bit (DEC-007). |

### Arbitration
| ID | Requirement |
|---|---|
| REQ-ARB-001 | One pending direction → serve it. |
| REQ-ARB-002 | Both pending in IDLE → serve `pref`; after every APB completion (OKAY or SLVERR) `pref` points to the other direction. |
| REQ-ARB-003 | The granted transfer is fixed until completion. |
| REQ-ARB-004 | Decode errors don't use the APB and don't touch `pref` (DEC-004). |
| REQ-ARB-005 | Under sustained contention with bounded `PREADY` and responses accepted promptly, read and write strictly alternate. |

### Reset
| ID | Requirement |
|---|---|
| REQ-RST-001 | Reset clears all slots, response valids, FSM (→ IDLE) and `pref` (→ write). |
| REQ-RST-002 | A transfer interrupted by reset is discarded: no APB completion, no B/R afterwards. |
| REQ-RST-003 | A pending response is dropped by reset. |

## 4. Timing summary

- **Write, zero wait, AW/W same cycle, BREADY high:** handshake at edge 0, FSM leaves IDLE at edge 1 (SETUP during cycle 1–2), ACCESS during cycle 2–3, completes at edge 3, `BVALID` visible after edge 3, slot free after the B handshake edge. So one transfer has 1 cycle of bridge latency plus 2 APB cycles.
- There is one IDLE cycle between back-to-back APB transfers (DEC-005). This keeps the arbiter simple; throughput isn't a goal of the baseline.

## 5. Internal state

`aw_full, w_full, wr_issued, awaddr_q, awprot_q, wdata_q, wstrb_q, bvalid_q, bresp_q`,
`ar_full, rd_issued, araddr_q, arprot_q, rvalid_q, rdata_q, rresp_q`,
`state_q, cur_write_q, cur_sel_q, pref_write_q`. All reset to 0 except `pref_write_q = 1`.
