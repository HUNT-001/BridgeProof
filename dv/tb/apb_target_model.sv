// BridgeProof - APB4 target model (verification infrastructure, not DUT).
// 4 KiB register bank, byte-strobe aware, configurable wait states and
// error injection. Configuration is set hierarchically by the testbench.
// Never alters DUT-driven controls.
module apb_target_model #(
  parameter int unsigned  ID    = 0,
  parameter logic [31:0]  BASE  = 32'h0
) (
  input  logic        pclk,
  input  logic        presetn,
  input  logic        psel,
  input  logic        penable,
  input  logic [31:0] paddr,
  input  logic        pwrite,
  input  logic [31:0] pwdata,
  input  logic [3:0]  pstrb,
  input  logic [2:0]  pprot,
  output logic        pready,
  output logic [31:0] prdata,
  output logic        pslverr
);

  // ---- configuration (written by TB) ----
  int unsigned  cfg_wait_min = 0;
  int unsigned  cfg_wait_max = 0;     // wait drawn in [min,max] per transfer
  bit           cfg_err_en   = 0;
  logic [31:0]  cfg_err_addr = '0;    // error when paddr == cfg_err_addr

  // ---- state ----
  logic [31:0]  mem [1024];     // initialised at power-on only (DEC-009)
  int unsigned  wait_target, wait_cnt;
  bit           in_xfer;
  int unsigned  n_xfers = 0;     // completed transfers (power-on count)

  function automatic logic [31:0] reset_value(logic [31:0] a);
    return {4'(ID + 1), 28'(a[11:0] * 32'h0001_0101)};
  endfunction

  wire [9:0] idx  = paddr[11:2];
  wire       hit  = cfg_err_en && (paddr == cfg_err_addr);
  wire       done = psel && penable && (wait_cnt == wait_target);

  assign pready  = done;
  assign pslverr = done && hit;
  assign prdata  = (done && !pwrite) ? mem[idx] : 32'h0;

  initial for (int i = 0; i < 1024; i++) mem[i] = reset_value(BASE + 32'(i * 4));

  always @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      wait_cnt <= 0;
      in_xfer  <= 0;
    end else begin
      if (psel && !penable) begin                // setup: draw wait count
        wait_target <= (cfg_wait_max > cfg_wait_min)
                       ? cfg_wait_min + ($urandom % (cfg_wait_max - cfg_wait_min + 1))
                       : cfg_wait_min;
        wait_cnt    <= 0;
        in_xfer     <= 1;
      end else if (psel && penable) begin
        if (done) begin
          in_xfer <= 0;
          n_xfers <= n_xfers + 1;
          if (pwrite && !hit)
            for (int b = 0; b < 4; b++)
              if (pstrb[b]) mem[idx][8*b +: 8] <= pwdata[8*b +: 8];
        end else begin
          wait_cnt <= wait_cnt + 1;
        end
      end
    end
  end

  // pprot is observed by the TB monitor; unused here by design.
  wire unused_ok = &{1'b0, pprot, paddr[31:12], paddr[1:0], in_xfer};

endmodule
