//
// Banked decrypted opcodes (64KB) in Analogue Pocket PSRAM (cram0).
// .rom map $68000-$77FFF. Low opcodes stay in MAIN BRAM.
// Flop FIFO only (no M10K). CPU stalls via CEN until ready.
//
module ops_bank_psram #(
	parameter real CLOCK_SPEED = 48.0
) (
	input  wire        clk,

	input  wire [24:0] ROMAD,
	input  wire  [7:0] ROMDT,
	input  wire        ROMEN,

	input  wire [15:0] cpu_addr,
	input  wire        req,
	output wire  [7:0] data,
	output wire        ready,

	output wire        download_busy,

	output wire [21:16] cram_a,
	inout  wire [15:0]  cram_dq,
	input  wire         cram_wait,
	output wire         cram_clk,
	output wire         cram_adv_n,
	output wire         cram_cre,
	output wire         cram_ce0_n,
	output wire         cram_ce1_n,
	output wire         cram_oe_n,
	output wire         cram_we_n,
	output wire         cram_ub_n,
	output wire         cram_lb_n
);

localparam int FIFO_DEPTH = 16;

wire dl = ROMEN & (ROMAD[18:0] >= 19'h68000) & (ROMAD[18:0] < 19'h78000);
wire [15:0] dl_byte = ROMAD[16:0] - 17'h08000;

reg         write_en = 1'b0, read_en = 1'b0;
reg  [21:0] ps_addr = 22'b0;
reg  [15:0] ps_data_in = 16'b0;
reg         write_high_byte = 1'b0, write_low_byte = 1'b0;
wire        read_avail, busy;
wire [15:0] ps_data_out;

psram #(.CLOCK_SPEED(CLOCK_SPEED)) u_ps (
	.clk(clk),
	.bank_sel(1'b0),
	.addr(ps_addr),
	.write_en(write_en),
	.data_in(ps_data_in),
	.write_high_byte(write_high_byte),
	.write_low_byte(write_low_byte),
	.read_en(read_en),
	.read_avail(read_avail),
	.data_out(ps_data_out),
	.busy(busy),
	.cram_a(cram_a),
	.cram_dq(cram_dq),
	.cram_wait(cram_wait),
	.cram_clk(cram_clk),
	.cram_adv_n(cram_adv_n),
	.cram_cre(cram_cre),
	.cram_ce0_n(cram_ce0_n),
	.cram_ce1_n(cram_ce1_n),
	.cram_oe_n(cram_oe_n),
	.cram_we_n(cram_we_n),
	.cram_ub_n(cram_ub_n),
	.cram_lb_n(cram_lb_n)
);

// Tiny flop FIFO — APF is ~1 byte / 12 clk_sys, so 16 words is plenty.
(* ramstyle = "logic" *) reg [15:0] fifo_word  [0:FIFO_DEPTH-1];
(* ramstyle = "logic" *) reg [15:0] fifo_waddr [0:FIFO_DEPTH-1];
reg [3:0] fifo_wptr = 4'd0;
reg [3:0] fifo_rptr = 4'd0;
reg [4:0] fifo_count = 5'd0;

wire fifo_full  = fifo_count[4];
wire fifo_empty = (fifo_count == 0);

reg  [1:0] wr_state = 2'd0;
reg  [1:0] rd_state = 2'd0;

assign download_busy = (fifo_count != 0) || (wr_state != 2'd0);

reg        have_lo = 1'b0;
reg  [7:0] lo_byte = 8'h00;
reg [15:0] lo_waddr = 16'h0;

reg [15:0] rd_byte_addr = 16'b0;
reg        cache_valid = 1'b0;
reg [15:0] cache_addr = 16'b0;
reg  [7:0] data_r = 8'h00;
reg        ready_r = 1'b1;

assign data  = data_r;
assign ready = ready_r;

wire cache_hit = cache_valid && (cache_addr == cpu_addr);

wire dl_even = dl & ~dl_byte[0];
wire dl_odd  = dl &  dl_byte[0];
wire pushing = dl_odd & have_lo & ~fifo_full;
wire popping = (wr_state == 2'd0) & ~busy & ~fifo_empty & (rd_state == 2'd0);

always @(posedge clk) begin
	write_en <= 1'b0;
	read_en  <= 1'b0;

	case (wr_state)
		2'd0: if (popping) begin
			ps_addr         <= {6'b0, fifo_waddr[fifo_rptr]};
			ps_data_in      <= fifo_word[fifo_rptr];
			write_high_byte <= 1'b1;
			write_low_byte  <= 1'b1;
			write_en        <= 1'b1;
			cache_valid     <= 1'b0;
			fifo_rptr       <= fifo_rptr + 1'b1;
			wr_state        <= 2'd1;
		end
		2'd1: begin
			if (busy) wr_state <= 2'd2;
			else      write_en <= 1'b1;
		end
		2'd2: if (!busy) wr_state <= 2'd0;
		default: wr_state <= 2'd0;
	endcase

	case (rd_state)
		2'd0: if (req && !cache_hit && wr_state == 2'd0 && !busy && fifo_empty) begin
			ps_addr         <= {6'b0, cpu_addr[15:1]};
			write_high_byte <= 1'b0;
			write_low_byte  <= 1'b0;
			read_en         <= 1'b1;
			rd_byte_addr    <= cpu_addr;
			rd_state        <= 2'd1;
		end
		2'd1: begin
			if (busy) rd_state <= 2'd2;
			else      read_en <= 1'b1;
		end
		2'd2: if (read_avail) begin
			data_r      <= rd_byte_addr[0] ? ps_data_out[15:8] : ps_data_out[7:0];
			cache_addr  <= rd_byte_addr;
			cache_valid <= 1'b1;
			rd_state    <= 2'd0;
		end
		default: rd_state <= 2'd0;
	endcase

	if (dl_even) begin
		have_lo  <= 1'b1;
		lo_byte  <= ROMDT;
		lo_waddr <= dl_byte[15:1];
	end else if (dl_odd) begin
		have_lo <= 1'b0;
		if (have_lo && !fifo_full) begin
			fifo_word[fifo_wptr]  <= {ROMDT, lo_byte};
			fifo_waddr[fifo_wptr] <= lo_waddr;
			fifo_wptr             <= fifo_wptr + 1'b1;
		end
	end

	case ({pushing, popping})
		2'b10: fifo_count <= fifo_count + 1'b1;
		2'b01: fifo_count <= fifo_count - 1'b1;
		default: ;
	endcase

	if (!req)
		ready_r <= 1'b1;
	else if (cache_hit)
		ready_r <= 1'b1;
	else
		ready_r <= 1'b0;
end

endmodule
