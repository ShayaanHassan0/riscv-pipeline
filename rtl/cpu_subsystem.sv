// Core + split L1 caches. This is the synthesizable unit: its only external
// interface is two line-granularity memory ports.
module cpu_subsystem #(
  parameter ICACHE_LINES = 64,
  parameter DCACHE_LINES = 64,
  parameter BP_MODE      = 1,
  parameter BTB_BITS     = 6,
  parameter GHR_BITS     = 8
) (
  input  logic         clk,
  input  logic         rst,

  // instruction memory port
  output logic         i_req,
  output logic [31:0]  i_addr,
  input  logic         i_done,
  input  logic [127:0] i_rdata,

  // data memory port
  output logic         d_req,
  output logic         d_we,
  output logic [31:0]  d_addr,
  output logic [127:0] d_wdata,
  input  logic         d_done,
  input  logic [127:0] d_rdata,

  output logic         halt,

  output logic [31:0]  cnt_cycles,
  output logic [31:0]  cnt_instret,
  output logic [31:0]  cnt_ctrl,
  output logic [31:0]  cnt_mispred,
  output logic [31:0]  cnt_loaduse,
  output logic [31:0]  cnt_ifstall,
  output logic [31:0]  cnt_dstall,
  output logic [31:0]  ic_accesses,
  output logic [31:0]  ic_misses,
  output logic [31:0]  dc_accesses,
  output logic [31:0]  dc_misses,
  output logic [31:0]  dc_writebacks
);
  wire [31:0] if_addr, if_rdata;
  wire        if_ready, if_fire;

  wire        dm_req, dm_we, dm_ready;
  wire [31:0] dm_addr, dm_wdata, dm_rdata;
  wire [3:0]  dm_wstrb;

  riscv_core #(.BP_MODE(BP_MODE), .BTB_BITS(BTB_BITS), .GHR_BITS(GHR_BITS)) u_core (
    .clk(clk), .rst(rst),
    .if_addr(if_addr), .if_rdata(if_rdata), .if_ready(if_ready), .if_fire(if_fire),
    .dm_req(dm_req), .dm_we(dm_we), .dm_addr(dm_addr), .dm_wdata(dm_wdata),
    .dm_wstrb(dm_wstrb), .dm_rdata(dm_rdata), .dm_ready(dm_ready),
    .halt(halt),
    .cnt_cycles(cnt_cycles), .cnt_instret(cnt_instret), .cnt_ctrl(cnt_ctrl),
    .cnt_mispred(cnt_mispred), .cnt_loaduse(cnt_loaduse),
    .cnt_ifstall(cnt_ifstall), .cnt_dstall(cnt_dstall)
  );

  icache #(.NUM_LINES(ICACHE_LINES)) u_ic (
    .clk(clk), .rst(rst),
    .addr(if_addr), .rdata(if_rdata), .ready(if_ready), .fire(if_fire),
    .mem_req(i_req), .mem_addr(i_addr), .mem_done(i_done), .mem_rdata(i_rdata),
    .stat_accesses(ic_accesses), .stat_misses(ic_misses)
  );

  dcache #(.NUM_LINES(DCACHE_LINES)) u_dc (
    .clk(clk), .rst(rst),
    .req(dm_req), .we(dm_we), .addr(dm_addr), .wdata(dm_wdata), .wstrb(dm_wstrb),
    .rdata(dm_rdata), .ready(dm_ready),
    .mem_req(d_req), .mem_we(d_we), .mem_addr(d_addr), .mem_wdata(d_wdata),
    .mem_done(d_done), .mem_rdata(d_rdata),
    .stat_accesses(dc_accesses), .stat_misses(dc_misses), .stat_writebacks(dc_writebacks)
  );
endmodule
