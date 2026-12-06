// BridgeProof - address decoder (REQ-MAP-001..005)
// Pure combinational. Windows are 4 KiB, 4 KiB-aligned (checked at
// elaboration), so a window match is a compare of addr[31:12].
// sel is one-hot-or-zero because the windows are disjoint.
// ok = mapped AND 32-bit aligned.
module apb_decoder
  import bridge_pkg::*;
(
  input  logic [ADDR_W-1:0]   addr,
  output logic [N_TARGET-1:0] sel,
  output logic                ok
);

  localparam int unsigned WIN_LSB = 12;

  // Elaboration-time guard on the address map assumptions.
  if (T0_LIMIT != (T0_BASE | 32'h0000_0FFF) ||
      T1_LIMIT != (T1_BASE | 32'h0000_0FFF) ||
      T0_BASE[WIN_LSB-1:0] != '0 || T1_BASE[WIN_LSB-1:0] != '0 ||
      T0_BASE == T1_BASE) begin : g_map_check
    $error("apb_decoder: address map must be disjoint 4 KiB aligned windows");
  end

  logic aligned;

  always_comb begin
    aligned = (addr[1:0] == 2'b00);
    sel[0]  = aligned && (addr[ADDR_W-1:WIN_LSB] == T0_BASE[ADDR_W-1:WIN_LSB]);
    sel[1]  = aligned && (addr[ADDR_W-1:WIN_LSB] == T1_BASE[ADDR_W-1:WIN_LSB]);
    ok      = |sel;
  end

endmodule
