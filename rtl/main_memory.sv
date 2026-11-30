// Behavioural main memory with a fixed access latency and two requesters
// (instruction-cache port, data-cache port) sharing a single array.
//
// Protocol (per port): hold `req` (and addr/we/wdata) until `done` is seen.
// `done` is a one-cycle pulse, LATENCY cycles after the request is accepted.
// Transfers are 16-byte lines. The data port has priority; an access in
// flight is never pre-empted.
module main_memory #(
  parameter LATENCY   = 8,
  parameter MEM_WORDS = 16384
) (
  input  logic         clk,
  input  logic         rst,

  input  logic         i_req,
  input  logic [31:0]  i_addr,
  output logic         i_done,
  output logic [127:0] i_rdata,

  input  logic         d_req,
  input  logic         d_we,
  input  logic [31:0]  d_addr,
  input  logic [127:0] d_wdata,
  output logic         d_done,
  output logic [127:0] d_rdata
);
  localparam AW = $clog2(MEM_WORDS);

  logic [31:0] mem [0:MEM_WORDS-1];

  localparam [1:0] OWN_NONE = 2'd0, OWN_I = 2'd1, OWN_D = 2'd2;
  logic [1:0]   owner;
  logic [31:0]  lat_addr;
  logic         lat_we;
  logic [127:0] lat_wdata;
  logic [31:0]  cnt;

  wire busy = (owner != OWN_NONE);
  wire fin  = busy && (cnt == 32'd0);

  wire [AW-1:0] widx  = {lat_addr[AW+1:4], 2'b00};
  wire [127:0]  rline = {mem[widx + 3], mem[widx + 2], mem[widx + 1], mem[widx]};

  assign i_done  = fin && (owner == OWN_I);
  assign d_done  = fin && (owner == OWN_D);
  assign i_rdata = rline;
  assign d_rdata = rline;

  always_ff @(posedge clk) begin
    if (rst) begin
      owner     <= OWN_NONE;
      cnt       <= 32'd0;
      lat_addr  <= 32'd0;
      lat_we    <= 1'b0;
      lat_wdata <= 128'd0;
    end else if (!busy) begin
      if (d_req) begin
        owner     <= OWN_D;
        lat_addr  <= d_addr;
        lat_we    <= d_we;
        lat_wdata <= d_wdata;
        cnt       <= LATENCY - 1;
      end else if (i_req) begin
        owner     <= OWN_I;
        lat_addr  <= i_addr;
        lat_we    <= 1'b0;
        cnt       <= LATENCY - 1;
      end
    end else begin
      if (cnt != 32'd0) begin
        cnt <= cnt - 32'd1;
      end else begin
        if (lat_we) begin
          mem[widx]     <= lat_wdata[31:0];
          mem[widx + 1] <= lat_wdata[63:32];
          mem[widx + 2] <= lat_wdata[95:64];
          mem[widx + 3] <= lat_wdata[127:96];
        end
        owner <= OWN_NONE;
      end
    end
  end
endmodule
