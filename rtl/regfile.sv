// 32 x 32 register file: two async read ports, one write port.
// Write-through bypass: a read in the same cycle as a write to the same
// register returns the value being written (covers the WB -> ID hazard).
module regfile (
  input  logic        clk,
  input  logic [4:0]  ra1,
  input  logic [4:0]  ra2,
  output logic [31:0] rd1,
  output logic [31:0] rd2,
  input  logic        we,
  input  logic [4:0]  wa,
  input  logic [31:0] wd
);
  logic [31:0] regs [0:31];

  integer i;
  initial begin
    for (i = 0; i < 32; i = i + 1) regs[i] = 32'b0;
  end

  always_ff @(posedge clk) begin
    if (we && (wa != 5'd0)) regs[wa] <= wd;
  end

  assign rd1 = (ra1 == 5'd0)       ? 32'b0 :
               (we && (wa == ra1)) ? wd    : regs[ra1];
  assign rd2 = (ra2 == 5'd0)       ? 32'b0 :
               (we && (wa == ra2)) ? wd    : regs[ra2];
endmodule
