// BridgeProof - shared types and the authoritative address map (REQ-MAP-*).
// Any other copy of these constants (UVM config, Python tools) must be
// generated from or checked against this file.
package bridge_pkg;

  localparam int unsigned ADDR_W   = 32;
  localparam int unsigned DATA_W   = 32;
  localparam int unsigned STRB_W   = DATA_W / 8;
  localparam int unsigned N_TARGET = 2;

  // Address map (REQ-MAP-001)
  localparam logic [ADDR_W-1:0] T0_BASE  = 32'h0000_0000;
  localparam logic [ADDR_W-1:0] T0_LIMIT = 32'h0000_0FFF;
  localparam logic [ADDR_W-1:0] T1_BASE  = 32'h0000_1000;
  localparam logic [ADDR_W-1:0] T1_LIMIT = 32'h0000_1FFF;

  // AXI response encodings (REQ-RSP-001)
  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_EXOKAY = 2'b01;  // never generated
  localparam logic [1:0] RESP_SLVERR = 2'b10;
  localparam logic [1:0] RESP_DECERR = 2'b11;

  // APB transfer controller states (REQ-APB-001)
  typedef enum logic [1:0] {
    APB_IDLE   = 2'd0,
    APB_SETUP  = 2'd1,
    APB_ACCESS = 2'd2
  } apb_state_e;

endpackage
