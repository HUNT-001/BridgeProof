// BridgeProof - Milestone 1 self-checking smoke testbench (non-UVM).
//
// Purpose: prove the RTL baseline against the directed matrix old_val UVM
// infrastructure exists. The reference model below is independent of the
// DUT: it decodes with range compares (not the RTL decoder), keeps its own
// memory image, and never reads DUT internal state.
//
// Timing discipline (DEC-008): TB drives and samples on the falling edge;
// the DUT samples on the rising edge. Every task starts and ends on a negedge.
//
// Usage: +seed=<n>  +test=<name|all>  +ntxn=<n> (random_smoke length)
`timescale 1ns/1ps
module tb_top;
  import bridge_pkg::*;

  // ---------------------------------------------------------------- clock/reset
  logic aclk = 1'b0, aresetn = 1'b0;
  always #5 aclk = ~aclk;

  // ---------------------------------------------------------------- AXI
  logic        awvalid = 0, awready;  logic [31:0] awaddr = 0; logic [2:0] awprot = 0;
  logic        wvalid  = 0, wready;   logic [31:0] wdata  = 0; logic [3:0] wstrb  = 0;
  logic        bvalid,  bready = 0;   logic [1:0]  bresp;
  logic        arvalid = 0, arready;  logic [31:0] araddr = 0; logic [2:0] arprot = 0;
  logic        rvalid,  rready = 0;   logic [31:0] rdata;      logic [1:0] rresp;

  // ---------------------------------------------------------------- APB
  logic [1:0]  psel; logic penable, pwrite; logic [31:0] paddr, pwdata;
  logic [3:0]  pstrb; logic [2:0] pprot;
  logic [1:0]  pready, pslverr; logic [31:0] prdata [2];

  axi_apb_bridge dut (
    .aclk, .aresetn,
    .s_awvalid(awvalid), .s_awready(awready), .s_awaddr(awaddr), .s_awprot(awprot),
    .s_wvalid(wvalid),   .s_wready(wready),   .s_wdata(wdata),   .s_wstrb(wstrb),
    .s_bvalid(bvalid),   .s_bready(bready),   .s_bresp(bresp),
    .s_arvalid(arvalid), .s_arready(arready), .s_araddr(araddr), .s_arprot(arprot),
    .s_rvalid(rvalid),   .s_rready(rready),   .s_rdata(rdata),   .s_rresp(rresp),
    .m_psel(psel), .m_penable(penable), .m_paddr(paddr), .m_pwrite(pwrite),
    .m_pwdata(pwdata), .m_pstrb(pstrb), .m_pprot(pprot),
    .m_pready(pready), .m_prdata(prdata), .m_pslverr(pslverr)
  );

  apb_target_model #(.ID(0), .BASE(T0_BASE)) t0 (
    .pclk(aclk), .presetn(aresetn), .psel(psel[0]), .penable, .paddr, .pwrite,
    .pwdata, .pstrb, .pprot, .pready(pready[0]), .prdata(prdata[0]), .pslverr(pslverr[0]));
  apb_target_model #(.ID(1), .BASE(T1_BASE)) t1 (
    .pclk(aclk), .presetn(aresetn), .psel(psel[1]), .penable, .paddr, .pwrite,
    .pwdata, .pstrb, .pprot, .pready(pready[1]), .prdata(prdata[1]), .pslverr(pslverr[1]));

  // ---------------------------------------------------------------- APB monitor
  typedef struct {
    bit wr; logic [1:0] sel; logic [31:0] addr, wdata, rdata;
    logic [3:0] strb; logic [2:0] prot; bit err; longint cycle;
  } apb_txn_t;
  apb_txn_t apb_log [$];
  longint   cycle = 0;

  always @(posedge aclk) begin
    cycle <= cycle + 1;
    if (aresetn && penable && |(psel & pready)) begin
      apb_txn_t t;
      t.wr = pwrite; t.sel = psel; t.addr = paddr; t.wdata = pwdata; t.strb = pstrb;
      t.prot = pprot; t.err = |(psel & pslverr); t.cycle = cycle;
      t.rdata = psel[0] ? prdata[0] : prdata[1];
      apb_log.push_back(t);
    end
  end

  // ---------------------------------------------------------------- bookkeeping
  int    n_checks = 0, n_errors = 0;
  string cur_test = "";
  bit    abort = 0;                        // set during reset to unwind drivers
  int    rst_log_idx = 0;                  // apb_log size at last reset release
  longint last_progress = 0;
  localparam int TIMEOUT_CYCLES = 2000;

  task automatic check(bit cond, string msg);
    n_checks++;
    if (!cond) begin
      n_errors++;
      $display("[FAIL] %s cycle=%0d : %s", cur_test, cycle, msg);
    end
  endtask

  always @(posedge aclk)
    if (cycle - last_progress > TIMEOUT_CYCLES) begin
      $display("[FAIL] %s : timeout, no progress for %0d cycles", cur_test, TIMEOUT_CYCLES);
      $fatal(1, "watchdog");
    end

  // ---------------------------------------------------------------- reference model
  logic [31:0] ref_mem [logic [31:0]];     // word address -> value

  function automatic bit ref_decode(logic [31:0] a, output int tgt);
    tgt = (a >= 32'h1000) ? 1 : 0;
    return (a[1:0] == 2'b00) && (a <= 32'h1FFF);
  endfunction

  function automatic logic [31:0] ref_read(logic [31:0] a);
    int tgt; void'(ref_decode(a, tgt));
    if (!ref_mem.exists(a)) ref_mem[a] = {4'(tgt + 1), 28'(a[11:0] * 32'h0001_0101)};
    return ref_mem[a];
  endfunction

  function automatic bit ref_tgt_err(int tgt, logic [31:0] a);
    return tgt == 0 ? (t0.cfg_err_en && t0.cfg_err_addr == a)
                    : (t1.cfg_err_en && t1.cfg_err_addr == a);
  endfunction

  // ---------------------------------------------------------------- AXI drivers
  task automatic drive_aw(logic [31:0] a, logic [2:0] p, int dly);
    repeat (dly) @(negedge aclk);
    awvalid = 1; awaddr = a; awprot = p;
    while (!awready && !abort) @(negedge aclk);
    @(negedge aclk); awvalid = 0;
  endtask

  task automatic drive_w(logic [31:0] d, logic [3:0] s, int dly);
    repeat (dly) @(negedge aclk);
    wvalid = 1; wdata = d; wstrb = s;
    while (!wready && !abort) @(negedge aclk);
    @(negedge aclk); wvalid = 0;
  endtask

  task automatic drive_ar(logic [31:0] a, logic [2:0] p, int dly);
    repeat (dly) @(negedge aclk);
    arvalid = 1; araddr = a; arprot = p;
    while (!arready && !abort) @(negedge aclk);
    @(negedge aclk); arvalid = 0;
  endtask

  task automatic wait_b(int stall, output logic [1:0] resp);
    resp = 'x;
    while (!bvalid && !abort) @(negedge aclk);
    repeat (stall) @(negedge aclk);
    if (abort) return;
    bready = 1; resp = bresp;
    @(negedge aclk); bready = 0;
    last_progress = cycle;
  endtask

  task automatic wait_r(int stall, output logic [31:0] data, output logic [1:0] resp);
    resp = 'x; data = 'x;
    while (!rvalid && !abort) @(negedge aclk);
    repeat (stall) @(negedge aclk);
    if (abort) return;
    rready = 1; resp = rresp; data = rdata;
    @(negedge aclk); rready = 0;
    last_progress = cycle;
  endtask

  // order: 0 = AW first, 1 = W first, 2 = same cycle; gap applies to the later one
  task automatic axi_write(logic [31:0] a, logic [31:0] d, logic [3:0] s, logic [2:0] p,
                           int order, int gap, int bstall, output logic [1:0] resp);
    fork
      drive_aw(a, p, order == 1 ? gap : 0);
      drive_w (d, s, order == 0 ? gap : 0);
    join
    wait_b(bstall, resp);
  endtask

  task automatic axi_read(logic [31:0] a, logic [2:0] p, int rstall,
                          output logic [31:0] data, output logic [1:0] resp);
    drive_ar(a, p, 0);
    wait_r(rstall, data, resp);
  endtask

  // ---------------------------------------------------------------- checked ops
  // Checked write: response, APB translation, routing, and reference update.
  task automatic do_write(logic [31:0] a, logic [31:0] d, logic [3:0] s = 4'hF,
                          logic [2:0] p = 3'b000, int order = 2, int gap = 0, int bstall = 0);
    int tgt; bit ok; logic [1:0] resp, exp; int n0 = apb_log.size();
    ok  = ref_decode(a, tgt);
    exp = !ok ? RESP_DECERR : (ref_tgt_err(tgt, a) ? RESP_SLVERR : RESP_OKAY);
    axi_write(a, d, s, p, order, gap, bstall, resp);
    check(resp == exp, $sformatf("WR %h BRESP=%0d exp=%0d", a, resp, exp));
    if (!ok) begin
      check(apb_log.size() == n0, $sformatf("WR %h decode error but APB transfer seen", a));
    end else begin
      check(apb_log.size() == n0 + 1, $sformatf("WR %h expected exactly 1 APB transfer, saw %0d",
                                                 a, apb_log.size() - n0));
      if (apb_log.size() == n0 + 1) begin
        apb_txn_t t = apb_log[n0];
        check(t.wr && t.sel == 2'(1 << tgt) && t.addr == a && t.wdata == d &&
              t.strb == s && t.prot == p,
              $sformatf("WR %h APB mismatch wr=%0b sel=%b addr=%h data=%h strb=%h prot=%0d",
                        a, t.wr, t.sel, t.addr, t.wdata, t.strb, t.prot));
      end
      if (exp == RESP_OKAY) begin
        logic [31:0] v = ref_read(a);
        for (int b = 0; b < 4; b++) if (s[b]) v[8*b +: 8] = d[8*b +: 8];
        ref_mem[a] = v;
      end
    end
  endtask

  task automatic do_read(logic [31:0] a, logic [2:0] p = 3'b000, int rstall = 0);
    int tgt; bit ok; logic [1:0] resp, exp; logic [31:0] data; int n0 = apb_log.size();
    ok  = ref_decode(a, tgt);
    exp = !ok ? RESP_DECERR : (ref_tgt_err(tgt, a) ? RESP_SLVERR : RESP_OKAY);
    axi_read(a, p, rstall, data, resp);
    check(resp == exp, $sformatf("RD %h RRESP=%0d exp=%0d", a, resp, exp));
    if (!ok) begin
      check(apb_log.size() == n0, $sformatf("RD %h decode error but APB transfer seen", a));
    end else begin
      check(apb_log.size() == n0 + 1, $sformatf("RD %h expected exactly 1 APB transfer", a));
      if (apb_log.size() == n0 + 1) begin
        apb_txn_t t = apb_log[n0];
        check(!t.wr && t.sel == 2'(1 << tgt) && t.addr == a && t.prot == p && t.strb == 0,
              $sformatf("RD %h APB mismatch sel=%b addr=%h prot=%0d strb=%h",
                        a, t.sel, t.addr, t.prot, t.strb));
      end
      if (exp == RESP_OKAY)
        check(data == ref_read(a), $sformatf("RD %h RDATA=%h exp=%h", a, data, ref_read(a)));
    end
  endtask

  // ---------------------------------------------------------------- config helpers
  task automatic set_wait(int tgt, int unsigned mn, int unsigned mx);
    if (tgt == 0) begin t0.cfg_wait_min = mn; t0.cfg_wait_max = mx; end
    else          begin t1.cfg_wait_min = mn; t1.cfg_wait_max = mx; end
  endtask

  task automatic set_err(int tgt, bit en, logic [31:0] a = 0);
    if (tgt == 0) begin t0.cfg_err_en = en; t0.cfg_err_addr = a; end
    else          begin t1.cfg_err_en = en; t1.cfg_err_addr = a; end
  endtask

  task automatic defaults();
    set_wait(0, 0, 0); set_wait(1, 0, 0); set_err(0, 0); set_err(1, 0);
  endtask

  task automatic apply_reset(int cycles = 3);
    @(negedge aclk);
    abort = 1; aresetn = 0;
    awvalid = 0; wvalid = 0; arvalid = 0; bready = 0; rready = 0;
    repeat (cycles) @(negedge aclk);
    aresetn = 1;
    rst_log_idx = apb_log.size();
    @(negedge aclk); abort = 0;
    last_progress = cycle;
  endtask

  task automatic expect_quiet(int cycles, string why);
    repeat (cycles) begin
      @(negedge aclk);
      check(!bvalid && !rvalid && psel == 0, $sformatf("%s: unexpected activity", why));
    end
  endtask

  // ================================================================ tests
  task automatic t001_reset_idle();
    repeat (5) @(negedge aclk);
    check(awready && wready && arready, "READYs not high after reset");
    expect_quiet(10, "idle after reset");
  endtask

  task automatic t002_005_basic();
    do_write(32'h0000_0010, 32'hDEAD_BEEF);          // T002
    do_write(32'h0000_1020, 32'hCAFE_F00D);          // T003
    do_read (32'h0000_0010);                         // T004
    do_read (32'h0000_1020);                         // T005
    do_read (32'h0000_0FFC);                         // last word of t0 (reset value)
    do_read (32'h0000_1000);                         // first word of t1
  endtask

  task automatic t006_009_aw_w_order();
    do_write(32'h0000_0100, 32'h1111_0001, 4'hF, 0, 0, 3);   // T006 AW first, gap 3
    do_write(32'h0000_1104, 32'h2222_0002, 4'hF, 0, 1, 3);   // T007 W first, gap 3
    do_write(32'h0000_0108, 32'h3333_0003, 4'hF, 0, 2, 0);   // T008 same cycle
    do_write(32'h0000_110C, 32'h4444_0004, 4'hF, 0, 0, 25);  // T009 long gap AW first
    do_write(32'h0000_0110, 32'h5555_0005, 4'hF, 0, 1, 25);  // T009 long gap W first
    foreach (ref_mem[a]) if (a inside {32'h100, 32'h1104, 32'h108, 32'h110C, 32'h110}) do_read(a);
  endtask

  task automatic t010_012_wait_states();
    for (int w = 0; w <= 7; w++) begin
      set_wait(0, w, w); set_wait(1, w, w);
      do_write(32'h0000_0200 + 32'(w * 4), 32'hA000_0000 | 32'(w));
      do_read (32'h0000_0200 + 32'(w * 4));
      do_write(32'h0000_1200 + 32'(w * 4), 32'hB000_0000 | 32'(w));
      do_read (32'h0000_1200 + 32'(w * 4));
    end
    defaults();
  endtask

  task automatic t013_014_backpressure();
    for (int st = 1; st <= 9; st += 4) begin
      do_write(32'h0000_0300, 32'h0BAD_0000 | 32'(st), 4'hF, 0, 2, 0, st);  // T013
      do_read (32'h0000_0300, 0, st);                                        // T014
    end
    set_err(0, 1, 32'h0000_0304);
    do_write(32'h0000_0304, 32'h0, 4'hF, 0, 2, 0, 6);                       // stalled SLVERR
    do_read (32'h0000_0304, 0, 6);
    do_write(32'h0000_3000, 32'h0, 4'hF, 0, 2, 0, 6);                       // stalled DECERR
    do_read (32'h0000_3000, 0, 6);
    defaults();
  endtask

  task automatic t015_016_strobes();
    logic [3:0] pats [] = '{4'b0001, 4'b0010, 4'b0100, 4'b1000, 4'b0011, 4'b1100,
                           4'b0101, 4'b1010, 4'b0111, 4'b1110, 4'b1111};
    foreach (pats[i]) begin
      do_write(32'h0000_1400, 32'h0102_0304 * 32'(i + 1), pats[i]);         // T015
      do_read (32'h0000_1400);
    end
    do_write(32'h0000_0400, 32'hFFFF_FFFF, 4'b0000);                         // T016
    do_read (32'h0000_0400);
  endtask

  task automatic t017_018_slverr();
    set_err(0, 1, 32'h0000_0500);
    set_err(1, 1, 32'h0000_1500);
    do_write(32'h0000_0500, 32'h1234_5678);    // T017: SLVERR, no update
    do_read (32'h0000_0500);                   // T018: SLVERR
    do_write(32'h0000_1500, 32'h1234_5678);
    do_read (32'h0000_1500);
    do_write(32'h0000_0504, 32'h8765_4321);    // neighbour still OKAY
    do_read (32'h0000_0504);
    defaults();
    do_read (32'h0000_0500);                   // value unchanged by failed write
  endtask

  task automatic t019_022_decerr();
    logic [31:0] unm [] = '{32'h0000_2000, 32'h0001_0000, 32'h8000_0000, 32'hFFFF_FFFC};
    logic [31:0] una [] = '{32'h0000_0001, 32'h0000_0002, 32'h0000_0003, 32'h0000_1FFF};
    foreach (unm[i]) begin do_write(unm[i], 32'h5A5A_5A5A); do_read(unm[i]); end  // T019/T020
    foreach (una[i]) begin do_write(una[i], 32'h5A5A_5A5A); do_read(una[i]); end  // T021/T022
    do_read(32'h0000_0000);  // aligned neighbour untouched
  endtask

  task automatic t_pprot();
    for (int p = 0; p < 8; p++) begin
      do_write(32'h0000_0600, 32'(p), 4'hF, 3'(p));
      do_read (32'h0000_1600, 3'(p));
    end
  endtask

  // T023: write and read become pending in the same cycle while APB is idle.
  // Expected winner is predicted from observable history only (REQ-ARB-002,
  // DEC-005): write after reset, otherwise opposite of the last APB transfer.
  // Each rep is primed with a lone write or read so both winners are exercised.
  task automatic t023_rw_pending_together();
    for (int rep = -1; rep < 6; rep++) begin
      logic [1:0] br, rr; logic [31:0] rd; int n0; bit exp_wr_first;
      logic [31:0] wa = 32'h0000_0700 + 32'((rep + 1) * 4), ra = 32'h0000_1700 + 32'((rep + 1) * 4);
      logic [31:0] exp_rd = ref_read(ra);
      if (rep < 0) apply_reset();                       // contention straight out of reset
      else if (rep % 2 == 0) do_write(32'h0000_07F0, 32'(rep));
      else                   do_read (32'h0000_17F0);
      if (rep % 2 == 0 && rep >= 0) ref_mem[32'h0000_07F0] = 32'(rep);
      repeat (3) @(negedge aclk);                       // APB idle, responses drained
      exp_wr_first = (apb_log.size() == rst_log_idx) ? 1'b1 : !apb_log[$].wr;
      n0 = apb_log.size();
      set_wait(0, 3, 3); set_wait(1, 3, 3);
      fork
        axi_write(wa, 32'hC0DE_0000 | 32'(rep + 1), 4'hF, 0, 2, 0, 0, br);
        axi_read (ra, 0, 0, rd, rr);
      join
      check(br == RESP_OKAY && rr == RESP_OKAY && rd == exp_rd,
            $sformatf("concurrent rep %0d: bresp=%0d rresp=%0d rdata=%h exp=%h", rep, br, rr, rd, exp_rd));
      check(apb_log.size() == n0 + 2, "concurrent: expected exactly 2 APB transfers");
      if (apb_log.size() == n0 + 2) begin
        check(apb_log[n0].wr != apb_log[n0 + 1].wr, "concurrent: both transfers same direction");
        check(apb_log[n0].wr == exp_wr_first,
              $sformatf("rep %0d: round-robin winner=%s expected=%s", rep,
                        apb_log[n0].wr ? "WR" : "RD", exp_wr_first ? "WR" : "RD"));
      end
      ref_mem[wa] = 32'hC0DE_0000 | 32'(rep + 1);
      defaults();
    end
  endtask

  // T024: sustained contention must alternate (round robin).
  task automatic t024_contention_fairness();
    int n0 = apb_log.size(); int N = 12; bit alt = 1;
    set_wait(0, 4, 4); set_wait(1, 4, 4);
    fork
      for (int i = 0; i < N; i++) begin
        logic [1:0] r; axi_write(32'h0000_0800 + 32'(i * 4), 32'(i), 4'hF, 0, 2, 0, 0, r);
        check(r == RESP_OKAY, "fairness: write resp");
      end
      for (int i = 0; i < N; i++) begin
        logic [1:0] r; logic [31:0] d; axi_read(32'h0000_1800 + 32'(i * 4), 0, 0, d, r);
        check(r == RESP_OKAY && d == ref_read(32'h0000_1800 + 32'(i * 4)), "fairness: read data");
      end
    join
    for (int i = 0; i < N; i++) ref_mem[32'h0000_0800 + 32'(i * 4)] = 32'(i);
    check(apb_log.size() == n0 + 2 * N, "fairness: transfer count");
    for (int i = n0 + 1; i < apb_log.size(); i++) if (apb_log[i].wr == apb_log[i - 1].wr) alt = 0;
    check(alt, "fairness: APB order did not alternate under sustained contention");
    defaults();
  endtask

  task automatic t025_026_back_to_back();
    for (int i = 0; i < 8; i++) do_read (32'h0000_0900 + 32'(i * 4));    // T025
    for (int i = 0; i < 8; i++) do_write(32'h0000_1900 + 32'(i * 4), 32'h9900_0000 | 32'(i)); // T026
    for (int i = 0; i < 8; i++) do_read (32'h0000_1900 + 32'(i * 4));
  endtask

  // T027/T028: reset while a write is in APB setup / access-wait.
  task automatic t_reset_mid_apb(bit in_access, string tag);
    logic [31:0] a = in_access ? 32'h0000_0A04 : 32'h0000_0A00;
    logic [31:0] old_val = ref_read(a);
    int n0 = apb_log.size();
    set_wait(0, 12, 12);
    fork begin logic [1:0] r; axi_write(a, 32'hBAD0_BAD0, 4'hF, 0, 2, 0, 0, r); end join_none
    if (in_access) while (!(penable && psel[0])) @(negedge aclk);
    else           while (!(psel[0] && !penable)) @(negedge aclk);
    apply_reset();
    defaults();
    expect_quiet(20, tag);
    check(apb_log.size() == n0, {tag, ": APB completion recorded for aborted transfer"});
    do_read(a);                                            // must read the old value
    check(ref_read(a) == old_val, {tag, ": reference changed"});
  endtask

  // T029: reset while B (then R) response is stalled.
  task automatic t029_reset_in_resp_stall();
    logic [31:0] a = 32'h0000_0B00;
    fork drive_aw(a, 0, 0); drive_w(32'h7777_7777, 4'hF, 0); join
    while (!bvalid) @(negedge aclk);
    repeat (5) @(negedge aclk);
    ref_mem[a] = 32'h7777_7777;           // APB write completed old_val reset
    apply_reset();
    expect_quiet(20, "T029 B-stall reset");
    do_read(a);
    drive_ar(a, 0, 0);
    while (!rvalid) @(negedge aclk);
    repeat (5) @(negedge aclk);
    apply_reset();
    expect_quiet(20, "T029 R-stall reset");
    do_write(a, 32'h8888_8888);           // bridge fully usable afterwards
    do_read(a);
  endtask

  // T030: seeded random smoke (sequential traffic, random timing/data/config).
  task automatic t030_random_smoke(int ntxn);
    for (int i = 0; i < ntxn; i++) begin
      int cls = $urandom_range(0, 9);
      int tg  = $urandom_range(0, 1);
      logic [31:0] a;
      case (cls)
        8:       a = (tg ? 32'h0000_1000 : 32'h0) | 32'($urandom_range(0, 4095)) | 32'($urandom_range(1, 3)); // unaligned
        9:       a = 32'h0000_2000 + 32'($urandom_range(0, 16'hFFFF) << 2);                                     // unmapped
        default: a = (tg ? 32'h0000_1000 : 32'h0) | 32'($urandom_range(0, 1023) << 2);                          // mapped
      endcase
      set_wait(0, $urandom_range(0, 2), $urandom_range(2, 8));
      set_wait(1, $urandom_range(0, 2), $urandom_range(2, 8));
      if ($urandom_range(0, 9) == 0) set_err(tg, 1, a); else begin set_err(0, 0); set_err(1, 0); end
      if ($urandom_range(0, 1))
        do_write(a, $urandom, 4'($urandom), 3'($urandom), $urandom_range(0, 2),
                 $urandom_range(1, 6), $urandom_range(0, 5));
      else
        do_read(a, 3'($urandom), $urandom_range(0, 5));
    end
    defaults();
  endtask

  // ---------------------------------------------------------------- runner
  task automatic run(string name, string sel);
    int e0;
    if (sel != "all" && sel != name) return;
    e0 = n_errors;
    cur_test = name; last_progress = cycle;
    case (name)
      "T001_reset_idle":        t001_reset_idle();
      "T002_005_basic":         t002_005_basic();
      "T006_009_aw_w_order":    t006_009_aw_w_order();
      "T010_012_wait_states":   t010_012_wait_states();
      "T013_014_backpressure":  t013_014_backpressure();
      "T015_016_strobes":       t015_016_strobes();
      "T017_018_slverr":        t017_018_slverr();
      "T019_022_decerr":        t019_022_decerr();
      "T031_pprot":             t_pprot();
      "T023_rw_pending":        t023_rw_pending_together();
      "T024_fairness":          t024_contention_fairness();
      "T025_026_back_to_back":  t025_026_back_to_back();
      "T027_reset_in_setup":    t_reset_mid_apb(0, "T027");
      "T028_reset_in_wait":     t_reset_mid_apb(1, "T028");
      "T029_reset_resp_stall":  t029_reset_in_resp_stall();
      "T030_random_smoke":      t030_random_smoke(ntxn);
      default: ;
    endcase
    $display("[%s] %s", n_errors == e0 ? "PASS" : "FAIL", name);
  endtask

  int    seed = 1, ntxn = 400;
  string test_sel = "all";

  initial begin
    void'($value$plusargs("seed=%d", seed));
    void'($value$plusargs("ntxn=%d", ntxn));
    void'($value$plusargs("test=%s", test_sel));
    void'($urandom(seed));
    $display("[INFO] seed=%0d test=%s ntxn=%0d", seed, test_sel, ntxn);
    if ($test$plusargs("vcd")) begin $dumpfile("waves.vcd"); $dumpvars(0, tb_top); end
    defaults();
    repeat (4) @(negedge aclk);
    aresetn = 1;
    @(negedge aclk);

    run("T001_reset_idle",       test_sel);
    run("T002_005_basic",        test_sel);
    run("T006_009_aw_w_order",   test_sel);
    run("T010_012_wait_states",  test_sel);
    run("T013_014_backpressure", test_sel);
    run("T015_016_strobes",      test_sel);
    run("T017_018_slverr",       test_sel);
    run("T019_022_decerr",       test_sel);
    run("T031_pprot",            test_sel);
    run("T023_rw_pending",       test_sel);
    run("T024_fairness",         test_sel);
    run("T025_026_back_to_back", test_sel);
    run("T027_reset_in_setup",   test_sel);
    run("T028_reset_in_wait",    test_sel);
    run("T029_reset_resp_stall", test_sel);
    run("T030_random_smoke",     test_sel);

    $display("[SUMMARY] seed=%0d checks=%0d errors=%0d apb_transfers=%0d cycles=%0d",
             seed, n_checks, n_errors, apb_log.size(), cycle);
    if (n_errors != 0) $fatal(1, "smoke FAILED");
    $display("[RESULT] PASS");
    $finish;
  end

endmodule
