// TLB ENTRY 32
module c7btlb
(
   input               clk,
   input               resetn,

   // search port
   input               s_vld,  // ifu/lsu requires address translation
   input  [18:0]       s_vppn, // vppn aka vpn2, two vpns
   input               s_odd_page, // Select page 1 if high
   input  [ 9:0]       s_asid,
   output              s_found,
   output [ 4:0]       s_index,
   output [19:0]       s_pfn,
   //output [ 2:0]       s_c,
   output              s_d,
   output              s_v,
   output [ 1:0]       s_mat,
   output [ 1:0]       s_plv,

   // write port
   input               we,
   input  [ 4:0]       w_index,
   input  [18:0]       w_vppn,
   input  [ 9:0]       w_asid,
   input               w_g,
   input  [ 5:0]       w_ps,
   input               w_e,
   input               w_v0,
   input               w_d0,
   input  [ 1:0]       w_mat0,
   input  [ 1:0]       w_plv0,
   input  [19:0]       w_ppn0,
   input               w_v1,
   input               w_d1,
   input  [ 1:0]       w_mat1,
   input  [ 1:0]       w_plv1,
   input  [19:0]       w_ppn1,

   // read port
   input  [ 4:0]       r_index,
   output [18:0]       r_vppn,
   output [ 9:0]       r_asid,
   output              r_g,
   output [ 5:0]       r_ps,
   output              r_e,
   output              r_v0,
   output              r_d0,
   output [ 1:0]       r_mat0,
   output [ 1:0]       r_plv0,
   output [19:0]       r_ppn0,
   output              r_v1,
   output              r_d1,
   output [ 1:0]       r_mat1,
   output [ 1:0]       r_plv1,
   output [19:0]       r_ppn1,

   // invalid port
   input               inv_en,
   input  [ 4:0]       inv_op,
   input  [ 9:0]       inv_asid,
   //input  [18:0]       inv_vpn
   input  [18:0]       inv_vppn
);

   // TLB entries
   // TLBHI
   reg        tlb_e        [31:0];
   reg [ 9:0] tlb_asid     [31:0];
   reg        tlb_g        [31:0];
   reg [ 5:0] tlb_ps       [31:0];
   reg [18:0] tlb_vppn     [31:0];

   // TLBLO0
   reg        tlb_v0       [31:0];
   reg        tlb_d0       [31:0];
   reg [ 1:0] tlb_plv0     [31:0];
   reg [ 1:0] tlb_mat0     [31:0];
   reg [19:0] tlb_ppn0     [31:0];

   // TLBLO1
   reg        tlb_v1       [31:0];
   reg        tlb_d1       [31:0];
   reg [ 1:0] tlb_plv1     [31:0];
   reg [ 1:0] tlb_mat1     [31:0];
   reg [19:0] tlb_ppn1     [31:0];


   // Search port is combinational at the input; enc32 runs before the
   // pipeline register so the registered state is the 5-bit match index
   // plus match_found (match_q is not used).  The output mux + downstream
   // loads run in the second cycle; the external 1-cycle search latency
   // is preserved:
   //
   //   cycle N   : s_vld / s_vppn sampled by the comparator array and enc32
   //   cycle N+1 : match_index_q valid, mux drives s_found / s_pfn / ...

   integer j, k;

   // uty: test

   // 声明测试线（wire 数组）
   wire        test_tlb_e    [31:0];
   wire [ 9:0] test_tlb_asid [31:0];
   wire        test_tlb_g    [31:0];
   wire [ 5:0] test_tlb_ps   [31:0];
   wire [18:0] test_tlb_vppn [31:0];
   wire        test_tlb_v0   [31:0];
   wire        test_tlb_d0   [31:0];
   wire [ 1:0] test_tlb_plv0 [31:0];
   wire [ 1:0] test_tlb_mat0 [31:0];
   wire [19:0] test_tlb_ppn0 [31:0];
   wire        test_tlb_v1   [31:0];
   wire        test_tlb_d1   [31:0];
   wire [ 1:0] test_tlb_plv1 [31:0];
   wire [ 1:0] test_tlb_mat1 [31:0];
   wire [19:0] test_tlb_ppn1 [31:0];
   
   // 使用 generate 将内部寄存器连接到测试线
   genvar i;
   generate
       for (i = 0; i < 32; i = i + 1) begin : gen_tlb_test
           assign test_tlb_e[i]    = tlb_e[i];
           assign test_tlb_asid[i] = tlb_asid[i];
           assign test_tlb_g[i]    = tlb_g[i];
           assign test_tlb_ps[i]   = tlb_ps[i];
           assign test_tlb_vppn[i] = tlb_vppn[i];
           assign test_tlb_v0[i]   = tlb_v0[i];
           assign test_tlb_d0[i]   = tlb_d0[i];
           assign test_tlb_plv0[i] = tlb_plv0[i];
           assign test_tlb_mat0[i] = tlb_mat0[i];
           assign test_tlb_ppn0[i] = tlb_ppn0[i];
           assign test_tlb_v1[i]   = tlb_v1[i];
           assign test_tlb_d1[i]   = tlb_d1[i];
           assign test_tlb_plv1[i] = tlb_plv1[i];
           assign test_tlb_mat1[i] = tlb_mat1[i];
           assign test_tlb_ppn1[i] = tlb_ppn1[i];
       end
   endgenerate
   //

   // ---------- Reset, Write, and Invalidation (merged) ----------
   always @(posedge clk or negedge resetn) begin
      if (!resetn) begin
         // Reset: clear all valid bits
         for (j = 0; j < 32; j = j + 1) begin
            tlb_e[j] <= 1'b0;
         end
      end else begin
         // Invalidation (highest priority among write-like operations)
         // Supported operations (inv_op encoding):
         // 0: invalidate all entries (global)
         // 1: same as op 0
         // 2: invalidate all G=1
         // 3: invalidate all G=0
         // 4: invalidate by ASID and G=0
         // 5: invalidate by ASID, VPPN and G=0
         // 6: invalidate by (G=1 or ASID) and VPPN
         // others: no operation
         if (inv_en) begin
            case (inv_op)
               5'b00000: begin  // Global invalidate
                  for (k = 0; k < 32; k = k + 1) begin
                     tlb_e[k] <= 1'b0;
                  end
               end
               5'b00001: begin  // The same as op 0
                  for (k = 0; k < 32; k = k + 1) begin
                     tlb_e[k] <= 1'b0;
                  end
               end
               5'b00010: begin  // Invalidate all G=1
                  for (k = 0; k < 32; k = k + 1) begin
                     if (tlb_g[k] == 1'b1) begin
                        tlb_e[k] <= 1'b0;
                     end
                  end
               end
               5'b00011: begin  // Invalidate all G=0
                  for (k = 0; k < 32; k = k + 1) begin
                     if (tlb_g[k] == 1'b0) begin
                        tlb_e[k] <= 1'b0;
                     end
                  end
               end
               5'b00100: begin  // Invalidate by ASID and G=0
                  for (k = 0; k < 32; k = k + 1) begin
                     if ((tlb_g[k] == 1'b0) && (tlb_asid[k][9:0] == inv_asid[9:0])) begin
                        tlb_e[k] <= 1'b0;
                     end
                  end
               end
               5'b00101: begin  // Invalidate by ASID, VPPN and G=0
                  for (k = 0; k < 32; k = k + 1) begin
                     if ((tlb_g[k] == 1'b0) && (tlb_asid[k][9:0] == inv_asid[9:0]) && (tlb_vppn[k][18:0] == inv_vppn[18:0])) begin
                        tlb_e[k] <= 1'b0;
                     end
                  end
               end
               5'b00110: begin  // Invalidate by (G=1 or ASID) and VPPN
                  for (k = 0; k < 32; k = k + 1) begin
                     if (((tlb_g[k] == 1'b1) || (tlb_asid[k][9:0] == inv_asid[9:0])) && (tlb_vppn[k][18:0] == inv_vppn[18:0])) begin
                        tlb_e[k] <= 1'b0;
                     end
                  end
               end
               default: ; // no operation
            endcase
         end else if (we) begin
            // Normal write (only if no invalidation)
            tlb_vppn[w_index] <= w_vppn;
            tlb_e   [w_index] <= w_e;
            tlb_asid[w_index] <= w_asid;
            tlb_g   [w_index] <= w_g;
            tlb_ps  [w_index] <= w_ps;
            tlb_v0  [w_index] <= w_v0;
            tlb_d0  [w_index] <= w_d0;
            tlb_mat0[w_index] <= w_mat0;
            tlb_plv0[w_index] <= w_plv0;
            tlb_ppn0[w_index] <= w_ppn0;
            tlb_v1  [w_index] <= w_v1;
            tlb_d1  [w_index] <= w_d1;
            tlb_mat1[w_index] <= w_mat1;
            tlb_plv1[w_index] <= w_plv1;
            tlb_ppn1[w_index] <= w_ppn1;
         end
      end
   end

   // ---------- Match signal generation (first pipeline stage) ----------
   // Pure combinational compare against the current entry state.
   wire [31:0] match;

   generate
      for (i = 0; i < 32; i = i + 1) begin : match_gen
         assign match[i] = (s_vppn == tlb_vppn[i]) &&
                           ((s_asid == tlb_asid[i][9:0]) || tlb_g[i]) &&
                           tlb_e[i];
      end
   endgenerate

   // ---------- Priority encoder (first pipeline stage) ----------
   // enc32 runs on the combinational match vector.  Its 5-bit output is
   // registered; the second stage drives the data mux directly from the
   // registered index (no match_q, no one-hot select).
   wire [4:0] match_index_comb;
   enc32 u_enc32 (.in(match), .out(match_index_comb));

   wire match_found_comb = |match;

   // ---------- Pipeline register after enc32 ----------
   // match_index_q / match_found_q capture the encoder result and hit flag;
   // s_vld and s_odd_page are captured alongside so that the second stage
   // sees a consistent request (back-to-back searches on different pages
   // do not race against each other).
   reg [4:0] match_index_q;
   reg       match_found_q;
   reg       s_vld_q;
   reg       s_odd_page_q;

   always @(posedge clk or negedge resetn) begin
      if (!resetn) begin
         match_index_q <= 5'b0;
         match_found_q <= 1'b0;
         s_vld_q       <= 1'b0;
         s_odd_page_q  <= 1'b0;
      end else begin
         match_index_q <= match_index_comb;
         match_found_q <= match_found_comb;
         s_vld_q       <= s_vld;
         s_odd_page_q  <= s_odd_page;
      end
   end

   wire [4:0] match_index = match_index_q;

   // ---------- Page selection (combinational, second stage) ----------
   wire sel_v         = s_odd_page_q ? tlb_v1  [match_index] : tlb_v0  [match_index];
   wire sel_d         = s_odd_page_q ? tlb_d1  [match_index] : tlb_d0  [match_index];
   wire [1:0] sel_mat = s_odd_page_q ? tlb_mat1[match_index] : tlb_mat0[match_index];
   wire [1:0] sel_plv = s_odd_page_q ? tlb_plv1[match_index] : tlb_plv0[match_index];
   wire [19:0] sel_ppn= s_odd_page_q ? tlb_ppn1[match_index] : tlb_ppn0[match_index];

   // ---------- Output assignments (combinational) ----------
   // The final output registers from the previous revision are removed;
   // instead, s_found/s_pfn/... are the direct outputs of the second
   // pipeline stage. Externally the search latency remains 1 cycle:
   //
   //   t=0   s_vld / s_vppn sampled into match_index_q
   //   t=1   s_found / s_pfn / ... valid on the combinational outputs
   //
   // Downstream registers (LSU / CSR) sample the outputs on the t=1 -> t=2
   // rising edge, exactly as before.
   assign s_found = match_found_q && s_vld_q;
   assign s_index = match_index;
   assign s_pfn   = sel_ppn;
   assign s_d     = sel_d;
   assign s_v     = sel_v;
   assign s_mat   = sel_mat;
   assign s_plv   = sel_plv;


   // ---------- Read port ----------
   assign r_vppn = tlb_vppn[r_index];
   assign r_asid = tlb_asid[r_index];
   assign r_g    = tlb_g   [r_index];
   assign r_ps   = tlb_ps  [r_index];
   assign r_e    = tlb_e   [r_index];
   assign r_v0   = tlb_v0  [r_index];
   assign r_d0   = tlb_d0  [r_index];
   assign r_mat0 = tlb_mat0[r_index];
   assign r_plv0 = tlb_plv0[r_index];
   assign r_ppn0 = tlb_ppn0[r_index];
   assign r_v1   = tlb_v1  [r_index];
   assign r_d1   = tlb_d1  [r_index];
   assign r_mat1 = tlb_mat1[r_index];
   assign r_plv1 = tlb_plv1[r_index];
   assign r_ppn1 = tlb_ppn1[r_index];


endmodule


// ============================================================
// Submodules for priority encoder
// ============================================================

// 4-bit priority encoder (LSB first)
// Outputs valid and 2-bit index (0~3)
module enc4 (
    input  [3:0] in,
    output       valid,
    output [1:0] idx
);
    assign valid = |in;
    // Index of the least significant set bit
    //   in = xxx1 -> 0, xx10 -> 1, x100 -> 2, 1000 -> 3, 0000 -> 0
    assign idx[0] = ~in[0] & (in[1] | (~in[2] & in[3]));
    assign idx[1] = ~in[0] & ~in[1] & (in[2] | in[3]);
endmodule

// 8-bit priority encoder using two 4-bit encoders
module enc8 (
    input  [7:0] in,
    output       valid,
    output [2:0] idx  // 0~7
);
    wire       v_low, v_high;
    wire [1:0] i_low, i_high;

    enc4 low  (.in(in[3:0]), .valid(v_low), .idx(i_low));
    enc4 high (.in(in[7:4]), .valid(v_high), .idx(i_high));

    assign valid = v_low | v_high;
    // If low valid -> idx = i_low (0~3)
    // Else if high valid -> idx = 4 + i_high = {1'b1, i_high} (4~7)
    // Else idx = 0 (handled by default)
    assign idx = v_low ? {1'b0, i_low} : (v_high ? {1'b1, i_high} : 3'b0);
endmodule

// 16-bit priority encoder using two 8-bit encoders
module enc16 (
    input  [15:0] in,
    output        valid,
    output [3:0]  idx  // 0~15
);
    wire        v_low, v_high;
    wire [2:0]  i_low, i_high;

    enc8 low  (.in(in[7:0]),  .valid(v_low), .idx(i_low));
    enc8 high (.in(in[15:8]), .valid(v_high), .idx(i_high));

    assign valid = v_low | v_high;
    // If low valid -> idx = i_low (0~7)
    // Else if high valid -> idx = 8 + i_high = {1'b1, i_high} (8~15)
    assign idx = v_low ? {1'b0, i_low} : (v_high ? {1'b1, i_high} : 4'b0);
endmodule


// 32-bit priority encoder using two 16-bit encoders
module enc32 (
    input  [31:0] in,
    output [4:0]  out  // 0~31
);
    wire        v_low, v_high;
    wire [3:0]  i_low, i_high;

    enc16 low  (.in(in[15:0]), .valid(v_low), .idx(i_low));
    enc16 high (.in(in[31:16]), .valid(v_high), .idx(i_high));

    // If low valid -> idx = i_low (0~15)
    // Else if high valid -> idx = 16 + i_high = {1'b1, i_high} (16~31)
    // Else out = 0
    assign out = v_low ? {1'b0, i_low} : (v_high ? {1'b1, i_high} : 5'b0);
endmodule
