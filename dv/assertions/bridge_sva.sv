// BridgeProof - protocol and invariant assertions, bound to axi_apb_bridge.
// Each property: name, requirement ref, failing interface in the message.
// All properties are disabled while aresetn is low.
module bridge_sva
  import bridge_pkg::*;
(
  input logic                aclk,
  input logic                aresetn,
  // AXI
  input logic                s_bvalid, s_bready,
  input logic [1:0]          s_bresp,
  input logic                s_rvalid, s_rready,
  input logic [DATA_W-1:0]   s_rdata,
  input logic [1:0]          s_rresp,
  // APB
  input logic [N_TARGET-1:0] m_psel,
  input logic                m_penable,
  input logic [ADDR_W-1:0]   m_paddr,
  input logic                m_pwrite,
  input logic [DATA_W-1:0]   m_pwdata,
  input logic [STRB_W-1:0]   m_pstrb,
  input logic [2:0]          m_pprot,
  input logic [N_TARGET-1:0] m_pready,
  // internal (white-box invariants)
  input logic                aw_full, w_full,
  input apb_state_e          state_q
);

  wire sel_any   = |m_psel;
  wire sel_ready = |(m_psel & m_pready);

  // Explicit clock + reset on every property (Verilator 5.020 lacks
  // "default disable iff").
  `define BP_PROP(expr) @(posedge aclk) disable iff (!aresetn) (expr)

  // ---------------------------------------------------------------- APB
  // REQ-APB-005
  a_apb_psel_onehot0: assert property (`BP_PROP($onehot0(m_psel)))
    else $error("[SVA][APB] REQ-APB-005 PSEL not one-hot-or-zero: %b", m_psel);

  // REQ-APB-002
  a_apb_penable_needs_psel: assert property (`BP_PROP(m_penable |-> sel_any))
    else $error("[SVA][APB] REQ-APB-002 PENABLE without PSEL");

  // REQ-APB-001: setup (PSEL & !PENABLE) is followed by access next cycle
  a_apb_setup_then_access: assert property (`BP_PROP(sel_any && !m_penable |=> sel_any && m_penable))
    else $error("[SVA][APB] REQ-APB-001 setup not followed by access");

  // REQ-APB-001: access is entered only from setup
  a_apb_access_from_setup: assert property (`BP_PROP($rose(m_penable) |-> $past(sel_any && !m_penable)))
    else $error("[SVA][APB] REQ-APB-001 access entered without setup");

  // REQ-APB-003: controls stable through a stalled access
  a_apb_stable_in_wait: assert property (`BP_PROP(
    sel_any && m_penable && !sel_ready |=>
      $stable(m_psel) && $stable(m_paddr) && $stable(m_pwrite) &&
      $stable(m_pwdata) && $stable(m_pstrb) && $stable(m_pprot) && m_penable))
    else $error("[SVA][APB] REQ-APB-003 control changed during wait state");

  // REQ-APB-004: setup->access controls stable
  a_apb_stable_setup_to_access: assert property (`BP_PROP(
    sel_any && !m_penable |=>
      $stable(m_psel) && $stable(m_paddr) && $stable(m_pwrite) &&
      $stable(m_pwdata) && $stable(m_pstrb) && $stable(m_pprot)))
    else $error("[SVA][APB] REQ-APB-004 control changed between setup and access");

  // REQ-APB-006: PSTRB is zero for reads (APB4)
  a_apb_pstrb_zero_on_read: assert property (`BP_PROP(sel_any && !m_pwrite |-> m_pstrb == '0))
    else $error("[SVA][APB] REQ-APB-006 PSTRB non-zero on read");

  // ---------------------------------------------------------------- AXI
  // REQ-AXI-005
  a_axi_b_stable: assert property (`BP_PROP(s_bvalid && !s_bready |=> s_bvalid && $stable(s_bresp)))
    else $error("[SVA][AXI-B] REQ-AXI-005 BVALID/BRESP changed before handshake");

  // REQ-AXI-007
  a_axi_r_stable: assert property (`BP_PROP(s_rvalid && !s_rready |=>
                                   s_rvalid && $stable(s_rdata) && $stable(s_rresp)))
    else $error("[SVA][AXI-R] REQ-AXI-007 RVALID/RDATA/RRESP changed before handshake");

  // REQ-RSP-002: EXOKAY never generated
  a_axi_no_exokay: assert property (`BP_PROP((s_bvalid -> s_bresp != RESP_EXOKAY) &&
                                    (s_rvalid -> s_rresp != RESP_EXOKAY)))
    else $error("[SVA][AXI] REQ-RSP-002 EXOKAY generated");

  // ---------------------------------------------------------------- internal
  // REQ-AXI-004: no APB write before both AW and W are captured
  a_int_write_needs_aw_w: assert property (`BP_PROP(sel_any && m_pwrite |-> aw_full && w_full))
    else $error("[SVA][INT] REQ-AXI-004 APB write launched before AW and W captured");

  // REQ-APB-001: legal FSM encoding
  a_int_fsm_legal: assert property (`BP_PROP(state_q inside {APB_IDLE, APB_SETUP, APB_ACCESS}))
    else $error("[SVA][INT] illegal APB FSM state %0d", state_q);

  // ---------------------------------------------------------------- activation
  // Cover properties show the antecedents actually fire in the run.
  c_apb_wait:     cover property (`BP_PROP(sel_any && m_penable && !sel_ready));
  c_b_backpress:  cover property (`BP_PROP(s_bvalid && !s_bready));
  c_r_backpress:  cover property (`BP_PROP(s_rvalid && !s_rready));
  c_apb_write:    cover property (`BP_PROP(sel_any && m_penable && sel_ready && m_pwrite));
  c_apb_read:     cover property (`BP_PROP(sel_any && m_penable && sel_ready && !m_pwrite));

endmodule

`undef BP_PROP

bind axi_apb_bridge bridge_sva u_sva (.*);
