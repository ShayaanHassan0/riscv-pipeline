// Simulation top: CPU subsystem + behavioural main memory.
module top #(
  parameter MEM_LATENCY  = 8,
  parameter MEM_WORDS    = 16384,
  parameter ICACHE_LINES = 64,
  parameter DCACHE_LINES = 64,
  parameter BP_MODE      = 1,
  parameter BTB_BITS     = 6,
  parameter GHR_BITS     = 8
) (
  input  logic        clk,
  input  logic        rst,
  output logic        halt,
  output logic [31:0] cnt_cycles,
  output logic [31:0] cnt_instret,
  output logic [31:0] cnt_ctrl,
  output logic [31:0] cnt_mispred,
  output logic [31:0] cnt_loaduse,
  output logic [31:0] cnt_ifstall,
  output logic [31:0] cnt_dstall,
  output logic [31:0] ic_accesses,
  output logic [31:0] ic_misses,
  output logic [31:0] dc_accesses,
  output logic [31:0] dc_misses,
  output logic [31:0] dc_writebacks
);
  wire         i_req, i_done, d_req, d_we, d_done;
  wire [31:0]  i_addr, d_addr;
  wire [127:0] i_rdata, d_rdata, d_wdata;

  cpu_subsystem #(
    .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES),
    .BP_MODE(BP_MODE), .BTB_BITS(BTB_BITS), .GHR_BITS(GHR_BITS)
  ) u_cpu (
    .clk(clk), .rst(rst),
    .i_req(i_req), .i_addr(i_addr), .i_done(i_done), .i_rdata(i_rdata),
    .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_wdata(d_wdata),
    .d_done(d_done), .d_rdata(d_rdata),
    .halt(halt),
    .cnt_cycles(cnt_cycles), .cnt_instret(cnt_instret), .cnt_ctrl(cnt_ctrl),
    .cnt_mispred(cnt_mispred), .cnt_loaduse(cnt_loaduse),
    .cnt_ifstall(cnt_ifstall), .cnt_dstall(cnt_dstall),
    .ic_accesses(ic_accesses), .ic_misses(ic_misses),
    .dc_accesses(dc_accesses), .dc_misses(dc_misses), .dc_writebacks(dc_writebacks)
  );

  main_memory #(.LATENCY(MEM_LATENCY), .MEM_WORDS(MEM_WORDS)) u_mem (
    .clk(clk), .rst(rst),
    .i_req(i_req), .i_addr(i_addr), .i_done(i_done), .i_rdata(i_rdata),
    .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_wdata(d_wdata),
    .d_done(d_done), .d_rdata(d_rdata)
  );
endmodule
