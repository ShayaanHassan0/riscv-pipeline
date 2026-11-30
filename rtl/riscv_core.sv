`include "defs.svh"

// 5-stage in-order RV32I pipeline: IF | ID | EX | MEM | WB
//
//  * Branches/jumps resolve in EX. Fetch is steered by a gshare + BTB
//    predictor; a wrong next-PC flushes IF/ID and ID/EX (2-cycle penalty).
//  * Data hazards: full forwarding (EX/MEM -> EX, MEM/WB -> EX, WB -> ID via
//    the register-file bypass). Load-use costs one bubble.
//  * Cache misses: an I-cache miss stalls fetch only (bubbles flow down). A
//    D-cache miss freezes IF/ID/EX/MEM and feeds bubbles into WB.
//  * ECALL/EBREAK halts: once it leaves EX, younger instructions are flushed
//    and fetch is frozen, so nothing after it can touch architectural state.
module riscv_core #(
  parameter BP_MODE  = 1,
  parameter BTB_BITS = 6,
  parameter GHR_BITS = 8
) (
  input  logic        clk,
  input  logic        rst,

  // instruction fetch (to I-cache)
  output logic [31:0] if_addr,
  input  logic [31:0] if_rdata,
  input  logic        if_ready,
  output logic        if_fire,

  // data memory (to D-cache)
  output logic        dm_req,
  output logic        dm_we,
  output logic [31:0] dm_addr,
  output logic [31:0] dm_wdata,
  output logic [3:0]  dm_wstrb,
  input  logic [31:0] dm_rdata,
  input  logic        dm_ready,

  output logic        halt,

  // performance counters
  output logic [31:0] cnt_cycles,
  output logic [31:0] cnt_instret,
  output logic [31:0] cnt_ctrl,       // control-flow instructions resolved
  output logic [31:0] cnt_mispred,    // ... of which mispredicted
  output logic [31:0] cnt_loaduse,    // load-use stall cycles
  output logic [31:0] cnt_ifstall,    // cycles the I-cache could not deliver
  output logic [31:0] cnt_dstall      // cycles the pipeline froze on a D-cache miss
);

  // =====================================================================
  // State: PC and pipeline registers
  // =====================================================================
  logic [31:0] pc;
  logic        halt_seen;

  // IF/ID
  logic                ifid_valid;
  logic [31:0]         ifid_pc, ifid_instr, ifid_pred_npc;
  logic [GHR_BITS-1:0] ifid_pred_idx;

  // ID/EX
  logic                idex_valid;
  logic [31:0]         idex_pc, idex_rs1_val, idex_rs2_val, idex_imm, idex_pred_npc;
  logic [4:0]          idex_rs1, idex_rs2, idex_rd;
  logic                idex_reg_write, idex_mem_read, idex_mem_write;
  logic                idex_alu_a_pc, idex_alu_a_zero, idex_alu_b_imm;
  logic [3:0]          idex_alu_op;
  logic                idex_is_branch, idex_is_jal, idex_is_jalr, idex_is_ecall;
  logic [2:0]          idex_funct3;
  logic [GHR_BITS-1:0] idex_pred_idx;

  // EX/MEM
  logic                exmem_valid;
  logic [31:0]         exmem_result, exmem_store_data;
  logic [4:0]          exmem_rd;
  logic                exmem_reg_write, exmem_mem_read, exmem_mem_write, exmem_is_ecall;
  logic [2:0]          exmem_funct3;

  // MEM/WB
  logic                memwb_valid;
  logic [31:0]         memwb_data;
  logic [4:0]          memwb_rd;
  logic                memwb_reg_write, memwb_is_ecall;

  // =====================================================================
  // IF: fetch + prediction
  // =====================================================================
  wire [31:0]          pred_npc;
  wire [GHR_BITS-1:0]  pred_idx;
  assign if_addr = pc;

  // predictor update bus (driven from EX, declared here for the instance)
  wire                 bp_upd_valid;
  wire                 bp_upd_taken;
  wire [31:0]          actual_npc;

  branch_predictor #(.MODE(BP_MODE), .BTB_BITS(BTB_BITS), .GHR_BITS(GHR_BITS)) u_bp (
    .clk        (clk),
    .rst        (rst),
    .pc         (pc),
    .pred_npc   (pred_npc),
    .pred_idx   (pred_idx),
    .upd_valid  (bp_upd_valid),
    .upd_pc     (idex_pc),
    .upd_is_cond(idex_is_branch),
    .upd_taken  (bp_upd_taken),
    .upd_target (actual_npc),
    .upd_idx    (idex_pred_idx)
  );

  // =====================================================================
  // ID: decode + register read
  // =====================================================================
  wire [4:0]  d_rs1, d_rs2, d_rd;
  wire [2:0]  d_funct3;
  wire [31:0] d_imm;
  wire        d_reg_write, d_mem_read, d_mem_write;
  wire        d_alu_a_pc, d_alu_a_zero, d_alu_b_imm;
  wire [3:0]  d_alu_op;
  wire        d_is_branch, d_is_jal, d_is_jalr, d_is_ecall;
  wire        d_uses_rs1, d_uses_rs2;

  decoder u_dec (
    .instr(ifid_instr),
    .rs1(d_rs1), .rs2(d_rs2), .rd(d_rd), .funct3(d_funct3), .imm(d_imm),
    .reg_write(d_reg_write), .mem_read(d_mem_read), .mem_write(d_mem_write),
    .alu_a_pc(d_alu_a_pc), .alu_a_zero(d_alu_a_zero), .alu_b_imm(d_alu_b_imm),
    .alu_op(d_alu_op),
    .is_branch(d_is_branch), .is_jal(d_is_jal), .is_jalr(d_is_jalr), .is_ecall(d_is_ecall),
    .uses_rs1(d_uses_rs1), .uses_rs2(d_uses_rs2)
  );

  wire [31:0] rf_rd1, rf_rd2;
  regfile u_rf (
    .clk(clk),
    .ra1(d_rs1), .ra2(d_rs2), .rd1(rf_rd1), .rd2(rf_rd2),
    .we(memwb_reg_write & memwb_valid), .wa(memwb_rd), .wd(memwb_data)
  );

  wire       load_use;
  wire [1:0] fwd_a, fwd_b;
  hazard_unit u_haz (
    .id_valid(ifid_valid),
    .id_rs1(d_rs1), .id_rs2(d_rs2),
    .id_uses_rs1(d_uses_rs1), .id_uses_rs2(d_uses_rs2),
    .idex_mem_read(idex_mem_read), .idex_rd(idex_rd),
    .ex_rs1(idex_rs1), .ex_rs2(idex_rs2),
    .exmem_rd(exmem_rd), .exmem_reg_write(exmem_reg_write),
    .memwb_rd(memwb_rd), .memwb_reg_write(memwb_reg_write),
    .load_use(load_use), .fwd_a(fwd_a), .fwd_b(fwd_b)
  );

  // =====================================================================
  // EX: forwarding, ALU, branch resolution
  // =====================================================================
  wire [31:0] fwd_rs1 = (fwd_a == 2'd1) ? exmem_result :
                        (fwd_a == 2'd2) ? memwb_data   : idex_rs1_val;
  wire [31:0] fwd_rs2 = (fwd_b == 2'd1) ? exmem_result :
                        (fwd_b == 2'd2) ? memwb_data   : idex_rs2_val;

  wire [31:0] alu_a = idex_alu_a_zero ? 32'b0 :
                      idex_alu_a_pc   ? idex_pc : fwd_rs1;
  wire [31:0] alu_b = idex_alu_b_imm  ? idex_imm : fwd_rs2;
  wire [31:0] alu_result;
  alu u_alu (.a(alu_a), .b(alu_b), .op(idex_alu_op), .y(alu_result));

  // branch comparator
  wire br_eq  = (fwd_rs1 == fwd_rs2);
  wire br_lt  = ($signed(fwd_rs1) < $signed(fwd_rs2));
  wire br_ltu = (fwd_rs1 < fwd_rs2);
  logic br_taken;
  always_comb begin
    case (idex_funct3)
      3'b000:  br_taken = br_eq;     // BEQ
      3'b001:  br_taken = ~br_eq;    // BNE
      3'b100:  br_taken = br_lt;     // BLT
      3'b101:  br_taken = ~br_lt;    // BGE
      3'b110:  br_taken = br_ltu;    // BLTU
      3'b111:  br_taken = ~br_ltu;   // BGEU
      default: br_taken = 1'b0;
    endcase
  end

  wire [31:0] ex_pc_plus4    = idex_pc + 32'd4;
  wire [31:0] ex_pc_plus_imm = idex_pc + idex_imm;

  logic        actual_taken;
  logic [31:0] actual_npc_r;
  always_comb begin
    actual_npc_r = ex_pc_plus4;
    actual_taken = 1'b0;
    if (idex_is_jalr) begin
      actual_npc_r = {alu_result[31:1], 1'b0};
      actual_taken = 1'b1;
    end else if (idex_is_jal) begin
      actual_npc_r = ex_pc_plus_imm;
      actual_taken = 1'b1;
    end else if (idex_is_branch && br_taken) begin
      actual_npc_r = ex_pc_plus_imm;
      actual_taken = 1'b1;
    end
  end
  assign actual_npc = actual_npc_r;

  // value written to rd: link address for JAL/JALR, ALU result otherwise
  wire [31:0] ex_result = (idex_is_jal | idex_is_jalr) ? ex_pc_plus4 : alu_result;

  // Mispredict = the PC fetched after this instruction is not where it goes.
  wire mispredict = idex_valid && (actual_npc != idex_pred_npc);

  // =====================================================================
  // MEM: D-cache access, store lane steering, load extraction
  // =====================================================================
  assign dm_req  = exmem_valid & (exmem_mem_read | exmem_mem_write);
  assign dm_we   = exmem_mem_write;
  assign dm_addr = exmem_result;

  always_comb begin
    case (exmem_funct3[1:0])
      2'b00: begin
        dm_wstrb = 4'b0001 << exmem_result[1:0];
        dm_wdata = {4{exmem_store_data[7:0]}};
      end
      2'b01: begin
        dm_wstrb = exmem_result[1] ? 4'b1100 : 4'b0011;
        dm_wdata = {2{exmem_store_data[15:0]}};
      end
      default: begin
        dm_wstrb = 4'b1111;
        dm_wdata = exmem_store_data;
      end
    endcase
  end

  wire [31:0] ld_shifted = dm_rdata >> {exmem_result[1:0], 3'b000};
  logic [31:0] ld_data;
  always_comb begin
    case (exmem_funct3)
      3'b000:  ld_data = {{24{ld_shifted[7]}},  ld_shifted[7:0]};    // LB
      3'b001:  ld_data = {{16{ld_shifted[15]}}, ld_shifted[15:0]};   // LH
      3'b100:  ld_data = {24'b0, ld_shifted[7:0]};                   // LBU
      3'b101:  ld_data = {16'b0, ld_shifted[15:0]};                  // LHU
      default: ld_data = ld_shifted;                                 // LW
    endcase
  end
  wire [31:0] mem_stage_value = exmem_mem_read ? ld_data : exmem_result;

  // =====================================================================
  // Pipeline control
  // =====================================================================
  wire dstall       = dm_req & ~dm_ready;          // freeze IF..MEM
  wire ex_fire      = idex_valid & ~dstall;        // EX instruction leaves EX this cycle
  wire redirect     = ex_fire & mispredict;
  wire ecall_flush  = ex_fire & idex_is_ecall;
  wire flush        = redirect | ecall_flush;
  wire front_stop   = halt_seen | ecall_flush | load_use;

  assign if_fire = if_ready & ~dstall & ~flush & ~load_use & ~halt_seen;
  assign halt    = memwb_valid & memwb_is_ecall;

  assign bp_upd_valid = ex_fire & (idex_is_branch | idex_is_jal | idex_is_jalr);
  assign bp_upd_taken = actual_taken;

`ifdef TRACE
  // one line per resolved control-flow instruction; diffed against the model
  always @(posedge clk) begin
    if (!rst && bp_upd_valid)
      $display("BR cyc=%0d pc=%08h pred=%08h act=%08h mis=%0d idx=%0d",
               cnt_cycles, idex_pc, idex_pred_npc, actual_npc, redirect, idex_pred_idx);
  end
`endif

  // =====================================================================
  // Sequential logic
  // =====================================================================
  always_ff @(posedge clk) begin
    if (rst) begin
      pc <= 32'd0;  halt_seen <= 1'b0;

      ifid_valid <= 1'b0; ifid_pc <= 32'd0; ifid_instr <= `NOP_INSTR;
      ifid_pred_npc <= 32'd0; ifid_pred_idx <= '0;

      idex_valid <= 1'b0; idex_pc <= 32'd0; idex_rs1_val <= 32'd0; idex_rs2_val <= 32'd0;
      idex_imm <= 32'd0; idex_pred_npc <= 32'd0;
      idex_rs1 <= 5'd0; idex_rs2 <= 5'd0; idex_rd <= 5'd0;
      idex_reg_write <= 1'b0; idex_mem_read <= 1'b0; idex_mem_write <= 1'b0;
      idex_alu_a_pc <= 1'b0; idex_alu_a_zero <= 1'b0; idex_alu_b_imm <= 1'b0;
      idex_alu_op <= 4'd0;
      idex_is_branch <= 1'b0; idex_is_jal <= 1'b0; idex_is_jalr <= 1'b0; idex_is_ecall <= 1'b0;
      idex_funct3 <= 3'd0; idex_pred_idx <= '0;

      exmem_valid <= 1'b0; exmem_result <= 32'd0; exmem_store_data <= 32'd0;
      exmem_rd <= 5'd0; exmem_reg_write <= 1'b0; exmem_mem_read <= 1'b0;
      exmem_mem_write <= 1'b0; exmem_is_ecall <= 1'b0; exmem_funct3 <= 3'd0;

      memwb_valid <= 1'b0; memwb_data <= 32'd0; memwb_rd <= 5'd0;
      memwb_reg_write <= 1'b0; memwb_is_ecall <= 1'b0;

      cnt_cycles <= 32'd0; cnt_instret <= 32'd0; cnt_ctrl <= 32'd0; cnt_mispred <= 32'd0;
      cnt_loaduse <= 32'd0; cnt_ifstall <= 32'd0; cnt_dstall <= 32'd0;
    end else begin
      // ---------------- performance counters ----------------
      cnt_cycles <= cnt_cycles + 32'd1;
      if (memwb_valid)                         cnt_instret <= cnt_instret + 32'd1;
      if (bp_upd_valid)                        cnt_ctrl    <= cnt_ctrl + 32'd1;
      if (redirect)                            cnt_mispred <= cnt_mispred + 32'd1;
      if (load_use & ~dstall)                  cnt_loaduse <= cnt_loaduse + 32'd1;
      if (~if_ready)                           cnt_ifstall <= cnt_ifstall + 32'd1;
      if (dstall)                              cnt_dstall  <= cnt_dstall + 32'd1;

      if (dstall) begin
        // ---- D-cache miss: freeze IF/ID/EX/MEM, bubble into WB.
        // The EX operands are re-captured through the forwarding muxes: the
        // MEM/WB register is about to become a bubble, so a value that was
        // being forwarded from it must be latched now or it would be lost.
        idex_rs1_val   <= fwd_rs1;
        idex_rs2_val   <= fwd_rs2;
        memwb_valid     <= 1'b0;
        memwb_reg_write <= 1'b0;
        memwb_is_ecall  <= 1'b0;
      end else begin
        // ---- MEM -> WB
        memwb_valid     <= exmem_valid;
        memwb_reg_write <= exmem_reg_write;
        memwb_rd        <= exmem_rd;
        memwb_data      <= mem_stage_value;
        memwb_is_ecall  <= exmem_is_ecall;

        // ---- EX -> MEM
        exmem_valid      <= idex_valid;
        exmem_result     <= ex_result;
        exmem_store_data <= fwd_rs2;
        exmem_rd         <= idex_rd;
        exmem_reg_write  <= idex_reg_write;
        exmem_mem_read   <= idex_mem_read;
        exmem_mem_write  <= idex_mem_write;
        exmem_funct3     <= idex_funct3;
        exmem_is_ecall   <= idex_is_ecall;

        // ---- ID -> EX
        if (flush | load_use | ~ifid_valid) begin
          idex_valid     <= 1'b0;
          idex_reg_write <= 1'b0;
          idex_mem_read  <= 1'b0;
          idex_mem_write <= 1'b0;
          idex_is_branch <= 1'b0;
          idex_is_jal    <= 1'b0;
          idex_is_jalr   <= 1'b0;
          idex_is_ecall  <= 1'b0;
        end else begin
          idex_valid      <= 1'b1;
          idex_pc         <= ifid_pc;
          idex_rs1_val    <= rf_rd1;
          idex_rs2_val    <= rf_rd2;
          idex_imm        <= d_imm;
          idex_pred_npc   <= ifid_pred_npc;
          idex_pred_idx   <= ifid_pred_idx;
          idex_rs1        <= d_rs1;
          idex_rs2        <= d_rs2;
          idex_rd         <= d_rd;
          idex_reg_write  <= d_reg_write;
          idex_mem_read   <= d_mem_read;
          idex_mem_write  <= d_mem_write;
          idex_alu_a_pc   <= d_alu_a_pc;
          idex_alu_a_zero <= d_alu_a_zero;
          idex_alu_b_imm  <= d_alu_b_imm;
          idex_alu_op     <= d_alu_op;
          idex_is_branch  <= d_is_branch;
          idex_is_jal     <= d_is_jal;
          idex_is_jalr    <= d_is_jalr;
          idex_is_ecall   <= d_is_ecall;
          idex_funct3     <= d_funct3;
        end

        // ---- IF -> ID
        if (flush | halt_seen) begin
          ifid_valid <= 1'b0;
        end else if (load_use) begin
          // hold IF/ID
        end else if (if_ready) begin
          ifid_valid    <= 1'b1;
          ifid_pc       <= pc;
          ifid_instr    <= if_rdata;
          ifid_pred_npc <= pred_npc;
          ifid_pred_idx <= pred_idx;
        end else begin
          ifid_valid <= 1'b0;                  // I-cache miss: bubble
        end

        // ---- PC
        if (redirect)                      pc <= actual_npc;
        else if (!front_stop && if_ready)  pc <= pred_npc;

        if (ecall_flush) halt_seen <= 1'b1;
      end
    end
  end

endmodule
