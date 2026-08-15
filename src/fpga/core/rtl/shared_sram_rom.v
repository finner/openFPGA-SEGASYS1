//
// Pocket SRAM: full 128KB sprite character ROM only ($20000-$3FFFF).
// Banked opcodes for wbmlb are in PSRAM (ops_bank_psram).
//
module shared_sram_rom (
	input  wire        clk,

	input  wire [24:0] ROMAD,
	input  wire  [7:0] ROMDT,
	input  wire        ROMEN,

	input  wire [17:0] spr_addr,
	output reg   [7:0] spr_data = 8'h00,

	output wire [16:0] sram_a,
	inout  wire [15:0] sram_dq,
	output wire        sram_oe_n,
	output wire        sram_we_n,
	output wire        sram_ub_n,
	output wire        sram_lb_n
);

wire spr_dl = ROMEN & (ROMAD[18:17] == 2'b01);

reg        wr_act = 1'b0;
reg [15:0] wr_word = 16'b0;
reg        wr_odd  = 1'b0;
reg  [7:0] wr_data = 8'h00;

always @(posedge clk) begin
	wr_act <= spr_dl;
	if (spr_dl) begin
		wr_word <= ROMAD[16:1];
		wr_odd  <= ROMAD[0];
		wr_data <= ROMDT;
	end
end

wire [15:0] spr_word = spr_addr[16:1];
wire        spr_odd  = spr_addr[0];

assign sram_a    = {1'b0, wr_act ? wr_word : spr_word};
assign sram_oe_n = wr_act ? 1'b1 : 1'b0;
assign sram_we_n = wr_act ? 1'b0 : 1'b1;
assign sram_lb_n = wr_act ? wr_odd  : 1'b0;
assign sram_ub_n = wr_act ? ~wr_odd : 1'b0;

assign sram_dq = wr_act
	? (wr_odd ? {wr_data, 8'hzz} : {8'hzz, wr_data})
	: 16'hzzzz;

reg spr_odd_d = 1'b0;

always @(posedge clk) begin
	spr_odd_d <= spr_odd;
	if (!wr_act)
		spr_data <= spr_odd_d ? sram_dq[15:8] : sram_dq[7:0];
end

endmodule
