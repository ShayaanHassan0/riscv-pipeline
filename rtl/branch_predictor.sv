// gshare direction predictor + direct-mapped BTB.
//
//  * Lookup (IF stage, combinational): the BTB supplies a target for PCs that
//    were previously seen as taken control-flow instructions. A hit is
//    predicted taken if the instruction is an unconditional jump, or if the
//    gshare counter for (PC xor GHR) is in a "taken" state.
//  * Update (EX stage, when the branch resolves): the 2-bit saturating counter,
//    the global history register and the BTB are updated. The PHT index used at
//    prediction time travels down the pipeline (upd_idx) so the same counter is
//    trained, even though the GHR has moved on since then.
//  * The GHR is updated non-speculatively (at resolution), which keeps recovery
//    trivial at the cost of slightly stale history.
//
// MODE = 0 disables prediction (always predict PC+4) for ablation studies.
module branch_predictor #(
  parameter MODE     = 1,
  parameter BTB_BITS = 6,
  parameter GHR_BITS = 8
) (
  input  logic                 clk,
  input  logic                 rst,

  // lookup
  input  logic [31:0]          pc,
  output logic [31:0]          pred_npc,
  output logic [GHR_BITS-1:0]  pred_idx,

  // update (from EX)
  input  logic                 upd_valid,
  input  logic [31:0]          upd_pc,
  input  logic                 upd_is_cond,
  input  logic                 upd_taken,
  input  logic [31:0]          upd_target,
  input  logic [GHR_BITS-1:0]  upd_idx
);
  localparam BTB_N = 1 << BTB_BITS;
  localparam PHT_N = 1 << GHR_BITS;
  localparam TAG_W = 32 - 2 - BTB_BITS;

  logic [BTB_N-1:0]   btb_valid;
  logic [BTB_N-1:0]   btb_uncond;
  logic [TAG_W-1:0]   btb_tag    [0:BTB_N-1];
  logic [31:0]        btb_target [0:BTB_N-1];
  logic [1:0]         pht        [0:PHT_N-1];
  logic [GHR_BITS-1:0] ghr;

  // ---- lookup
  wire [BTB_BITS-1:0] lk_idx = pc[BTB_BITS+1:2];
  wire [TAG_W-1:0]    lk_tag = pc[31:BTB_BITS+2];
  wire btb_hit    = btb_valid[lk_idx] && (btb_tag[lk_idx] == lk_tag);

  assign pred_idx = pc[GHR_BITS+1:2] ^ ghr;
  wire pht_taken  = pht[pred_idx][1];
  wire pred_taken = (MODE != 0) && btb_hit && (btb_uncond[lk_idx] || pht_taken);

  assign pred_npc = pred_taken ? btb_target[lk_idx] : (pc + 32'd4);

  // ---- update
  wire [BTB_BITS-1:0] up_bidx = upd_pc[BTB_BITS+1:2];
  integer i;

  always_ff @(posedge clk) begin
    if (rst) begin
      btb_valid  <= '0;
      btb_uncond <= '0;
      ghr        <= '0;
      // verilator lint_off BLKLOOPINIT
      for (i = 0; i < PHT_N; i = i + 1) pht[i] <= 2'b01;   // weakly not-taken
      // verilator lint_on BLKLOOPINIT
    end else if (upd_valid) begin
      if (upd_is_cond) begin
        if (upd_taken) begin
          if (pht[upd_idx] != 2'b11) pht[upd_idx] <= pht[upd_idx] + 2'd1;
        end else begin
          if (pht[upd_idx] != 2'b00) pht[upd_idx] <= pht[upd_idx] - 2'd1;
        end
        ghr <= {ghr[GHR_BITS-2:0], upd_taken};
      end
      if (upd_taken) begin
        btb_valid[up_bidx]  <= 1'b1;
        btb_uncond[up_bidx] <= ~upd_is_cond;
        btb_tag[up_bidx]    <= upd_pc[31:BTB_BITS+2];
        btb_target[up_bidx] <= upd_target;
      end
    end
  end
endmodule
