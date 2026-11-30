`include "defs.svh"

// Instruction decoder + immediate generator for RV32I.
module decoder (
  input  logic [31:0] instr,
  output logic [4:0]  rs1,
  output logic [4:0]  rs2,
  output logic [4:0]  rd,
  output logic [2:0]  funct3,
  output logic [31:0] imm,
  output logic        reg_write,
  output logic        mem_read,
  output logic        mem_write,
  output logic        alu_a_pc,      // ALU operand A = PC     (AUIPC)
  output logic        alu_a_zero,    // ALU operand A = 0      (LUI)
  output logic        alu_b_imm,     // ALU operand B = imm
  output logic [3:0]  alu_op,
  output logic        is_branch,
  output logic        is_jal,
  output logic        is_jalr,
  output logic        is_ecall,
  output logic        uses_rs1,
  output logic        uses_rs2
);
  wire [6:0] opcode  = instr[6:0];
  wire       f7_b5   = instr[30];

  assign rs1    = instr[19:15];
  assign rs2    = instr[24:20];
  assign rd     = instr[11:7];
  assign funct3 = instr[14:12];

  wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
  wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  wire [31:0] imm_u = {instr[31:12], 12'b0};
  wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

  // funct3 -> ALU op. is_reg selects whether funct7[5] can mean SUB.
  function automatic [3:0] alu_dec(input [2:0] f3, input b5, input is_reg);
    case (f3)
      3'b000:  alu_dec = (is_reg && b5) ? `ALU_SUB : `ALU_ADD;
      3'b001:  alu_dec = `ALU_SLL;
      3'b010:  alu_dec = `ALU_SLT;
      3'b011:  alu_dec = `ALU_SLTU;
      3'b100:  alu_dec = `ALU_XOR;
      3'b101:  alu_dec = b5 ? `ALU_SRA : `ALU_SRL;
      3'b110:  alu_dec = `ALU_OR;
      default: alu_dec = `ALU_AND;
    endcase
  endfunction

  always_comb begin
    imm        = 32'b0;
    reg_write  = 1'b0;
    mem_read   = 1'b0;
    mem_write  = 1'b0;
    alu_a_pc   = 1'b0;
    alu_a_zero = 1'b0;
    alu_b_imm  = 1'b0;
    alu_op     = `ALU_ADD;
    is_branch  = 1'b0;
    is_jal     = 1'b0;
    is_jalr    = 1'b0;
    is_ecall   = 1'b0;
    uses_rs1   = 1'b0;
    uses_rs2   = 1'b0;

    case (opcode)
      `OP_LUI: begin
        imm = imm_u; reg_write = 1'b1; alu_a_zero = 1'b1; alu_b_imm = 1'b1;
      end
      `OP_AUIPC: begin
        imm = imm_u; reg_write = 1'b1; alu_a_pc = 1'b1; alu_b_imm = 1'b1;
      end
      `OP_JAL: begin
        imm = imm_j; reg_write = 1'b1; is_jal = 1'b1;
      end
      `OP_JALR: begin
        imm = imm_i; reg_write = 1'b1; is_jalr = 1'b1; alu_b_imm = 1'b1; uses_rs1 = 1'b1;
      end
      `OP_BRANCH: begin
        imm = imm_b; is_branch = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
      end
      `OP_LOAD: begin
        imm = imm_i; reg_write = 1'b1; mem_read = 1'b1; alu_b_imm = 1'b1; uses_rs1 = 1'b1;
      end
      `OP_STORE: begin
        imm = imm_s; mem_write = 1'b1; alu_b_imm = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
      end
      `OP_IMM: begin
        imm = imm_i; reg_write = 1'b1; alu_b_imm = 1'b1; uses_rs1 = 1'b1;
        alu_op = alu_dec(funct3, f7_b5, 1'b0);
      end
      `OP_REG: begin
        reg_write = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
        alu_op = alu_dec(funct3, f7_b5, 1'b1);
      end
      `OP_SYSTEM: begin
        // ECALL / EBREAK both halt the simulation
        if (instr == 32'h00000073 || instr == 32'h00100073) is_ecall = 1'b1;
      end
      default: ; // FENCE and unknown opcodes behave as NOPs
    endcase
  end
endmodule
