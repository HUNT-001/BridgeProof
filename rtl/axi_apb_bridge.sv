// BridgeProof - AXI4-Lite subordinate to APB4 requester bridge
//
// Profile (see docs/design_spec.md):
//   * 32-bit address/data, 2 APB targets, one clock, active-low async reset
//   * one outstanding write slot + one outstanding read slot
//   * one APB transfer at a time, round-robin between pending read/write
//   * unmapped or unaligned -> DECERR without an APB transfer
//   * PSLVERR -> SLVERR
//
// Slot lifecycle (DEC-002):
//   AW slot occupied on the cycle after AWVALID&&AWREADY; W slot likewise.
//   Both are released together on the cycle after BVALID&&BREADY.
//   AR slot occupied after ARVALID&&ARREADY, released after RVALID&&RREADY.
//   xREADY = !slot_full, i.e. READY is a pure register output.
module axi_apb_bridge
  import bridge_pkg::*;
(
  input  logic                 aclk,
  input  logic                 aresetn,

  // AXI4-Lite write address
  input  logic                 s_awvalid,
  output logic                 s_awready,
  input  logic [ADDR_W-1:0]    s_awaddr,
  input  logic [2:0]           s_awprot,
  // AXI4-Lite write data
  input  logic                 s_wvalid,
  output logic                 s_wready,
  input  logic [DATA_W-1:0]    s_wdata,
  input  logic [STRB_W-1:0]    s_wstrb,
  // AXI4-Lite write response
  output logic                 s_bvalid,
  input  logic                 s_bready,
  output logic [1:0]           s_bresp,
  // AXI4-Lite read address
  input  logic                 s_arvalid,
  output logic                 s_arready,
  input  logic [ADDR_W-1:0]    s_araddr,
  input  logic [2:0]           s_arprot,
  // AXI4-Lite read data
  output logic                 s_rvalid,
  input  logic                 s_rready,
  output logic [DATA_W-1:0]    s_rdata,
  output logic [1:0]           s_rresp,

  // APB4 requester (shared bus, per-target PSEL and return signals)
  output logic [N_TARGET-1:0]  m_psel,
  output logic                 m_penable,
  output logic [ADDR_W-1:0]    m_paddr,
  output logic                 m_pwrite,
  output logic [DATA_W-1:0]    m_pwdata,
  output logic [STRB_W-1:0]    m_pstrb,
  output logic [2:0]           m_pprot,
  input  logic [N_TARGET-1:0]  m_pready,
  input  logic [DATA_W-1:0]    m_prdata [N_TARGET],
  input  logic [N_TARGET-1:0]  m_pslverr
);

  // ---------------------------------------------------------------- slots
  logic                aw_full, w_full, wr_issued;
  logic [ADDR_W-1:0]   awaddr_q;
  logic [2:0]          awprot_q;
  logic [DATA_W-1:0]   wdata_q;
  logic [STRB_W-1:0]   wstrb_q;
  logic                bvalid_q;
  logic [1:0]          bresp_q;

  logic                ar_full, rd_issued;
  logic [ADDR_W-1:0]   araddr_q;
  logic [2:0]          arprot_q;
  logic                rvalid_q;
  logic [DATA_W-1:0]   rdata_q;
  logic [1:0]          rresp_q;

  // ---------------------------------------------------------------- APB
  apb_state_e          state_q;
  logic                cur_write_q;      // direction of the active transfer
  logic [N_TARGET-1:0] cur_sel_q;
  logic                pref_write_q;     // round-robin preference

  // ---------------------------------------------------------------- decode
  logic [N_TARGET-1:0] wr_sel, rd_sel;
  logic                wr_ok, rd_ok;

  apb_decoder u_dec_wr (.addr(awaddr_q), .sel(wr_sel), .ok(wr_ok));
  apb_decoder u_dec_rd (.addr(araddr_q), .sel(rd_sel), .ok(rd_ok));

  // ---------------------------------------------------------------- handshakes
  wire aw_hs = s_awvalid && s_awready;
  wire w_hs  = s_wvalid  && s_wready;
  wire b_hs  = s_bvalid  && s_bready;
  wire ar_hs = s_arvalid && s_arready;
  wire r_hs  = s_rvalid  && s_rready;

  assign s_awready = !aw_full;
  assign s_wready  = !w_full;
  assign s_arready = !ar_full;
  assign s_bvalid  = bvalid_q;
  assign s_bresp   = bresp_q;
  assign s_rvalid  = rvalid_q;
  assign s_rdata   = rdata_q;
  assign s_rresp   = rresp_q;

  // A slot is "ready for service" once fully captured and not yet issued.
  wire wr_ready_svc = aw_full && w_full && !wr_issued;
  wire rd_ready_svc = ar_full && !rd_issued;

  // Decode failures retire without touching APB or the arbiter (DEC-004).
  wire wr_decerr = wr_ready_svc && !wr_ok;
  wire rd_decerr = rd_ready_svc && !rd_ok;

  // APB requests (mapped only)
  wire wr_req = wr_ready_svc && wr_ok;
  wire rd_req = rd_ready_svc && rd_ok;

  // Round-robin grant, evaluated only in IDLE (REQ-ARB-*)
  wire grant_wr = (state_q == APB_IDLE) && wr_req && (!rd_req ||  pref_write_q);
  wire grant_rd = (state_q == APB_IDLE) && rd_req && (!wr_req || !pref_write_q);

  // Selected-target return path
  logic                sel_pready, sel_pslverr;
  logic [DATA_W-1:0]   sel_prdata;

  always_comb begin
    sel_pready  = 1'b0;
    sel_pslverr = 1'b0;
    sel_prdata  = '0;
    for (int i = 0; i < N_TARGET; i++) begin
      if (cur_sel_q[i]) begin
        sel_pready  = m_pready[i];
        sel_pslverr = m_pslverr[i];
        sel_prdata  = m_prdata[i];
      end
    end
  end

  wire apb_done = (state_q == APB_ACCESS) && sel_pready;

  // ---------------------------------------------------------------- write slot
  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      aw_full   <= 1'b0;
      w_full    <= 1'b0;
      wr_issued <= 1'b0;
      awaddr_q  <= '0;
      awprot_q  <= '0;
      wdata_q   <= '0;
      wstrb_q   <= '0;
      bvalid_q  <= 1'b0;
      bresp_q   <= RESP_OKAY;
    end else begin
      if (aw_hs) begin
        aw_full  <= 1'b1;
        awaddr_q <= s_awaddr;
        awprot_q <= s_awprot;
      end
      if (w_hs) begin
        w_full  <= 1'b1;
        wdata_q <= s_wdata;
        wstrb_q <= s_wstrb;
      end
      if (grant_wr) wr_issued <= 1'b1;
      if (wr_decerr) begin
        wr_issued <= 1'b1;
        bvalid_q  <= 1'b1;
        bresp_q   <= RESP_DECERR;
      end
      if (apb_done && cur_write_q) begin
        bvalid_q <= 1'b1;
        bresp_q  <= sel_pslverr ? RESP_SLVERR : RESP_OKAY;
      end
      if (b_hs) begin
        bvalid_q  <= 1'b0;
        aw_full   <= 1'b0;
        w_full    <= 1'b0;
        wr_issued <= 1'b0;
      end
    end
  end

  // ---------------------------------------------------------------- read slot
  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      ar_full   <= 1'b0;
      rd_issued <= 1'b0;
      araddr_q  <= '0;
      arprot_q  <= '0;
      rvalid_q  <= 1'b0;
      rdata_q   <= '0;
      rresp_q   <= RESP_OKAY;
    end else begin
      if (ar_hs) begin
        ar_full  <= 1'b1;
        araddr_q <= s_araddr;
        arprot_q <= s_arprot;
      end
      if (grant_rd) rd_issued <= 1'b1;
      if (rd_decerr) begin
        rd_issued <= 1'b1;
        rvalid_q  <= 1'b1;
        rdata_q   <= '0;
        rresp_q   <= RESP_DECERR;
      end
      if (apb_done && !cur_write_q) begin
        rvalid_q <= 1'b1;
        rdata_q  <= sel_prdata;
        rresp_q  <= sel_pslverr ? RESP_SLVERR : RESP_OKAY;
      end
      if (r_hs) begin
        rvalid_q  <= 1'b0;
        ar_full   <= 1'b0;
        rd_issued <= 1'b0;
      end
    end
  end

  // ---------------------------------------------------------------- APB FSM
  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      state_q      <= APB_IDLE;
      cur_write_q  <= 1'b0;
      cur_sel_q    <= '0;
      pref_write_q <= 1'b1;   // DEC-005: write preferred out of reset
    end else begin
      unique case (state_q)
        APB_IDLE: begin
          if (grant_wr || grant_rd) begin
            state_q     <= APB_SETUP;
            cur_write_q <= grant_wr;
            cur_sel_q   <= grant_wr ? wr_sel : rd_sel;
          end
        end
        APB_SETUP: state_q <= APB_ACCESS;
        APB_ACCESS: begin
          if (sel_pready) begin
            state_q      <= APB_IDLE;
            cur_sel_q    <= '0;
            pref_write_q <= !cur_write_q;   // other direction next time
          end
        end
        default: state_q <= APB_IDLE;
      endcase
    end
  end

  // APB outputs: driven from captured slot state while a transfer is active,
  // zero in IDLE (DEC-006).
  wire apb_active = (state_q != APB_IDLE);

  always_comb begin
    m_psel    = apb_active ? cur_sel_q : '0;
    m_penable = (state_q == APB_ACCESS);
    m_pwrite  = apb_active && cur_write_q;
    m_paddr   = !apb_active ? '0 : (cur_write_q ? awaddr_q : araddr_q);
    m_pprot   = !apb_active ? '0 : (cur_write_q ? awprot_q : arprot_q); // DEC-007
    m_pwdata  = (apb_active && cur_write_q) ? wdata_q : '0;
    m_pstrb   = (apb_active && cur_write_q) ? wstrb_q : '0;           // APB4: 0 on reads
  end

endmodule
