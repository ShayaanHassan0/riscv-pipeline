// Hazard unit: operand forwarding (EX stage) and load-use detection (ID stage).
//
//   fwd_x = 0 : use the value read from the register file in ID
//   fwd_x = 1 : forward the EX/MEM result  (ALU / link value, 1 instr older)
//   fwd_x = 2 : forward the MEM/WB value   (ALU or load data, 2 instrs older)
//
// A load immediately followed by a consumer cannot be forwarded in time
// (load data is only available at the end of MEM), so ID is stalled for one
// cycle and a bubble is inserted into EX (load_use).
module hazard_unit (
  input  logic        id_valid,
  input  logic [4:0]  id_rs1,
  input  logic [4:0]  id_rs2,
  input  logic        id_uses_rs1,
  input  logic        id_uses_rs2,
  input  logic        idex_mem_read,
  input  logic [4:0]  idex_rd,

  input  logic [4:0]  ex_rs1,
  input  logic [4:0]  ex_rs2,
  input  logic [4:0]  exmem_rd,
  input  logic        exmem_reg_write,
  input  logic [4:0]  memwb_rd,
  input  logic        memwb_reg_write,

  output logic        load_use,
  output logic [1:0]  fwd_a,
  output logic [1:0]  fwd_b
);
  assign load_use = id_valid && idex_mem_read && (idex_rd != 5'd0) &&
                    ((id_uses_rs1 && (idex_rd == id_rs1)) ||
                     (id_uses_rs2 && (idex_rd == id_rs2)));

  always_comb begin
    fwd_a = 2'd0;
    if (exmem_reg_write && (exmem_rd != 5'd0) && (exmem_rd == ex_rs1))
      fwd_a = 2'd1;
    else if (memwb_reg_write && (memwb_rd != 5'd0) && (memwb_rd == ex_rs1))
      fwd_a = 2'd2;

    fwd_b = 2'd0;
    if (exmem_reg_write && (exmem_rd != 5'd0) && (exmem_rd == ex_rs2))
      fwd_b = 2'd1;
    else if (memwb_reg_write && (memwb_rd != 5'd0) && (memwb_rd == ex_rs2))
      fwd_b = 2'd2;
  end
endmodule
