// Direct-mapped instruction cache, 16-byte lines (4 words), combinational
// read (a hit costs no extra cycle). On a miss the FSM refills the whole line
// from the memory port; `ready` stays low until the line is installed and the
// lookup hits again.
module icache #(
  parameter NUM_LINES = 64
) (
  input  logic         clk,
  input  logic         rst,

  // core side
  input  logic [31:0]  addr,
  output logic [31:0]  rdata,
  output logic         ready,
  input  logic         fire,          // core consumes this fetch (statistics only)

  // memory side (line granularity)
  output logic         mem_req,
  output logic [31:0]  mem_addr,
  input  logic         mem_done,
  input  logic [127:0] mem_rdata,

  output logic [31:0]  stat_accesses,
  output logic [31:0]  stat_misses
);
  localparam IDX_W = $clog2(NUM_LINES);
  localparam TAG_W = 32 - 4 - IDX_W;

  logic [127:0]       data  [0:NUM_LINES-1];
  logic [TAG_W-1:0]   tags  [0:NUM_LINES-1];
  logic [NUM_LINES-1:0] valid;

  localparam S_IDLE = 1'b0, S_REFILL = 1'b1;
  logic        state;
  logic [31:0] miss_addr;

  wire [IDX_W-1:0] idx  = addr[IDX_W+3:4];
  wire [TAG_W-1:0] tag  = addr[31:IDX_W+4];
  wire [1:0]       word = addr[3:2];
  wire [127:0]     line = data[idx];
  wire hit = valid[idx] && (tags[idx] == tag);

  assign rdata    = line[word*32 +: 32];
  assign ready    = (state == S_IDLE) && hit;
  assign mem_req  = (state == S_REFILL);
  assign mem_addr = {miss_addr[31:4], 4'b0000};

  wire [IDX_W-1:0] miss_idx = miss_addr[IDX_W+3:4];

  always_ff @(posedge clk) begin
    if (rst) begin
      state         <= S_IDLE;
      valid         <= '0;
      miss_addr     <= 32'b0;
      stat_accesses <= 32'b0;
      stat_misses   <= 32'b0;
    end else begin
      if (fire) stat_accesses <= stat_accesses + 32'd1;
      case (state)
        S_IDLE: begin
          if (!hit) begin
            state       <= S_REFILL;
            miss_addr   <= addr;
            stat_misses <= stat_misses + 32'd1;
          end
        end
        S_REFILL: begin
          if (mem_done) begin
            data[miss_idx]  <= mem_rdata;
            tags[miss_idx]  <= miss_addr[31:IDX_W+4];
            valid[miss_idx] <= 1'b1;
            state           <= S_IDLE;
          end
        end
      endcase
    end
  end
endmodule
