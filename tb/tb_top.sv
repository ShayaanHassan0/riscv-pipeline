`timescale 1ns/1ps
// Self-checking testbench.
//   +PROG=<file.hex>      program image, one 32-bit word per line (required)
//   +EXPECT=<file.exp>    33 words: x0..x31 then retired-instruction count
//   +MAXCYCLES=<n>        watchdog (default 5,000,000)
//   +VCD                  dump waves to sim.vcd (build with WAVES=1)
module tb_top;
  parameter MEM_LATENCY  = 8;
  parameter MEM_WORDS    = 16384;
  parameter ICACHE_LINES = 64;
  parameter DCACHE_LINES = 64;
  parameter BP_MODE      = 1;
  parameter BTB_BITS     = 6;
  parameter GHR_BITS     = 8;

  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;

  wire        halt;
  wire [31:0] cycles, instret, ctrl, mispred, loaduse, ifstall, dstall;
  wire [31:0] ic_acc, ic_miss, dc_acc, dc_miss, dc_wb;

  top #(
    .MEM_LATENCY(MEM_LATENCY), .MEM_WORDS(MEM_WORDS),
    .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES),
    .BP_MODE(BP_MODE), .BTB_BITS(BTB_BITS), .GHR_BITS(GHR_BITS)
  ) dut (
    .clk(clk), .rst(rst), .halt(halt),
    .cnt_cycles(cycles), .cnt_instret(instret), .cnt_ctrl(ctrl),
    .cnt_mispred(mispred), .cnt_loaduse(loaduse),
    .cnt_ifstall(ifstall), .cnt_dstall(dstall),
    .ic_accesses(ic_acc), .ic_misses(ic_miss),
    .dc_accesses(dc_acc), .dc_misses(dc_miss), .dc_writebacks(dc_wb)
  );

  string  prog_file, exp_file;
  logic [31:0] expv [0:32];
  integer i, errors, maxc, have_exp;

  initial begin
    if (!$value$plusargs("PROG=%s", prog_file)) begin
      $display("ERROR: +PROG=<file.hex> is required");
      $finish;
    end
    have_exp = $value$plusargs("EXPECT=%s", exp_file);
    if (!$value$plusargs("MAXCYCLES=%d", maxc)) maxc = 5000000;

`ifdef WAVES
    if ($test$plusargs("VCD")) begin
      $dumpfile("sim.vcd");
      $dumpvars(0, tb_top);
    end
`endif

    // zero memory first, then load the program (same block => no init race)
    for (i = 0; i < MEM_WORDS; i = i + 1) dut.u_mem.mem[i] = 32'b0;
    $readmemh(prog_file, dut.u_mem.mem);
    if (have_exp != 0) $readmemh(exp_file, expv);

    repeat (4) @(posedge clk);
    #1 rst = 1'b0;

    // Sample on the falling edge so we never race the DUT's posedge updates.
    @(negedge clk);
    while (!halt && (cycles < maxc)) @(negedge clk);

    if (!halt) begin
      $display("RESULT TIMEOUT");
      $display("STATS cycles=%0d instret=%0d", cycles, instret);
      $finish;
    end

    @(negedge clk);   // one more cycle: the ECALL retires, regfile and counters settle
    errors = 0;
    if (have_exp != 0) begin
      for (i = 1; i < 32; i = i + 1) begin
        if (dut.u_cpu.u_core.u_rf.regs[i] !== expv[i]) begin
          errors = errors + 1;
          $display("MISMATCH x%0d: got %08h expected %08h", i,
                   dut.u_cpu.u_core.u_rf.regs[i], expv[i]);
        end
      end
      if (instret !== expv[32]) begin
        errors = errors + 1;
        $display("MISMATCH instret: got %0d expected %0d", instret, expv[32]);
      end
    end

    if (errors == 0) $display("RESULT PASS");
    else             $display("RESULT FAIL errors=%0d", errors);
    $display("STATS cycles=%0d instret=%0d ctrl=%0d mispred=%0d loaduse=%0d ifstall=%0d dstall=%0d ic_acc=%0d ic_miss=%0d dc_acc=%0d dc_miss=%0d dc_wb=%0d",
             cycles, instret, ctrl, mispred, loaduse, ifstall, dstall,
             ic_acc, ic_miss, dc_acc, dc_miss, dc_wb);
    $finish;
  end
endmodule
