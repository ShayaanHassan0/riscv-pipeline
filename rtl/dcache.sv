// Direct-mapped, write-back / write-allocate data cache, 16-byte lines.
//
//  * Hit: combinational read, store merged into the line (byte strobes) and the
//    dirty bit set, all in the cycle the request is presented.  `ready` = 1.
//  * Miss: FSM  IDLE -> (WB if victim dirty) -> REFILL -> IDLE.  `ready` stays 0
//    (the core freezes) until the refilled line hits.
module dcache #(
  parameter NUM_LINES = 64
) (
  input  logic         clk,
  input  logic         rst,

  // core side
  input  logic         req,
  input  logic         we,
  input  logic [31:0]  addr,
  input  logic [31:0]  wdata,       // already lane-aligned
  input  logic [3:0]   wstrb,
  output logic [31:0]  rdata,       // full aligned word
  output logic         ready,

  // memory side (line granularity)
  output logic         mem_req,
  output logic         mem_we,
  output logic [31:0]  mem_addr,
  output logic [127:0] mem_wdata,
  input  logic         mem_done,
  input  logic [127:0] mem_rdata,

  output logic [31:0]  stat_accesses,
  output logic [31:0]  stat_misses,
  output logic [31:0]  stat_writebacks
);
  localparam IDX_W = $clog2(NUM_LINES);
  localparam TAG_W = 32 - 4 - IDX_W;

  logic [127:0]         data  [0:NUM_LINES-1];
  logic [TAG_W-1:0]     tags  [0:NUM_LINES-1];
  logic [NUM_LINES-1:0] valid;
  logic [NUM_LINES-1:0] dirty;

  localparam [1:0] S_IDLE = 2'd0, S_WB = 2'd1, S_REFILL = 2'd2;
  logic [1:0]  state;
  logic [31:0] miss_addr;

  wire [IDX_W-1:0] idx  = addr[IDX_W+3:4];
  wire [TAG_W-1:0] tag  = addr[31:IDX_W+4];
  wire [1:0]       word = addr[3:2];
  wire [127:0]     line = data[idx];
  wire hit = valid[idx] && (tags[idx] == tag);

  assign rdata = line[word*32 +: 32];
  assign ready = req && (state == S_IDLE) && hit;

  // line with the store merged in
  logic [127:0] new_line;
  integer b;
  always_comb begin
    new_line = line;
    for (b = 0; b < 4; b = b + 1) begin
      if (wstrb[b]) new_line[word*32 + b*8 +: 8] = wdata[b*8 +: 8];
    end
  end

  // memory side
  wire [IDX_W-1:0] miss_idx = miss_addr[IDX_W+3:4];
  assign mem_req   = (state != S_IDLE);
  assign mem_we    = (state == S_WB);
  assign mem_addr  = (state == S_WB) ? {tags[miss_idx], miss_idx, 4'b0000}
                                     : {miss_addr[31:4], 4'b0000};
  assign mem_wdata = data[miss_idx];

  always_ff @(posedge clk) begin
    if (rst) begin
      state           <= S_IDLE;
      valid           <= '0;
      dirty           <= '0;
      miss_addr       <= 32'b0;
      stat_accesses   <= 32'b0;
      stat_misses     <= 32'b0;
      stat_writebacks <= 32'b0;
    end else begin
      case (state)
        S_IDLE: begin
          if (req) begin
            if (hit) begin
              stat_accesses <= stat_accesses + 32'd1;
              if (we) begin
                data[idx]  <= new_line;
                dirty[idx] <= 1'b1;
              end
            end else begin
              miss_addr   <= addr;
              stat_misses <= stat_misses + 32'd1;
              state       <= (valid[idx] && dirty[idx]) ? S_WB : S_REFILL;
            end
          end
        end
        S_WB: begin
          if (mem_done) begin
            stat_writebacks <= stat_writebacks + 32'd1;
            state           <= S_REFILL;
          end
        end
        S_REFILL: begin
          if (mem_done) begin
            data[miss_idx]  <= mem_rdata;
            tags[miss_idx]  <= miss_addr[31:IDX_W+4];
            valid[miss_idx] <= 1'b1;
            dirty[miss_idx] <= 1'b0;
            state           <= S_IDLE;
          end
        end
        default: state <= S_IDLE;
      endcase
    end
  end
endmodule
