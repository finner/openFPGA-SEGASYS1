// Copyright (c) 2017,19 MiSTer-X

`define EN_MCPU0_PRG (ROMAD[18:15]==4'b000_1)		// $08000-$0ffff
`define EN_MCPU0_OPS (ROMAD[18:15]==4'b1100)		// $60000-$67FFF low ops
`define EN_MCPU8_PRG (ROMAD[18:16]==3'b001)		// $10000-$1ffff
`define EN_KEY       (ROMAD[18:13]==6'b101_101) 	// $5a000-$5bfff


module SEGASYS1_MAIN
(
	input				CLK40M,
	input				RESET,

	input   [7:0]	INP0,
	input   [7:0]	INP1,
	input   [7:0]	INP2,
	input   [7:0]	DSW0,
	input   [7:0]	DSW1,
	input           system2,
	input   [7:0]   quirks,
	input           opcode_split,

	input				VBLK,
	input				VIDCS,
	input   [7:0]	VIDDO,
	output [15:0]	CPUAD,
	output  [7:0]	CPUDO,
	output		  	CPUWR,

	output reg		  SNDRQ,
	output reg [7:0] SNDNO,
	output reg [7:0] VIDMD,
	output reg [7:0] SNDCTL,

	input				ROMCL,
	input   [24:0]	ROMAD,
	input	  [7:0]	ROMDT,
	input				ROMEN,

	// Banked opcodes in PSRAM (64KB)
	input   [7:0]	ops_bank_dout,
	input			ops_bank_ready,
	output [15:0]	ops_bank_addr,
	output			ops_bank_req,

	output			has_opcode_roms_out,

	input 			PAUSE_N,
	input  [15:0]	HSAD,
	output [7:0]	HSDO,
	input  [7:0]	HSDI,
	input				HSWE
);

`include "quirks.vh"

reg [3:0] clkdiv;
always @(posedge CLK40M) clkdiv <= clkdiv+1'd1;
wire CLK3M_EN = clkdiv[2:0] == 0;
wire AXSCL   = CLK40M;

wire  [7:0]	CPUDI;
wire	cpu_m1, cpu_mreq, cpu_iorq, _cpu_rd, _cpu_wr;
wire [15:0] cpu_ad;

assign CPUAD = (quirks == NOBORANKA) && (cpu_ad[15:14] == 2'b11) && (cpu_ad[13] == cpu_ad[12]) ?
               cpu_ad ^ 16'h3000 : cpu_ad;

wire cpu_cs_mrom0 = (CPUAD[15]    == 1'b0 ) & cpu_mreq;
wire cpu_cs_mrom8 = (CPUAD[15:14] == 2'b10) & cpu_mreq;

// Detect wbmlb via Z80 reset vector at low-ops base $60000.
reg has_opcode_roms = 0;
reg has_mc8123_key = 0;
reg saw_ops_f3 = 0;
assign has_opcode_roms_out = has_opcode_roms;

always @(posedge CLK40M) begin
	if (ROMEN && (ROMAD == 25'd0)) begin
		has_opcode_roms <= 1'b0;
		has_mc8123_key  <= 1'b0;
		saw_ops_f3      <= 1'b0;
	end
	if (ROMEN && (ROMAD == 25'h60000))
		saw_ops_f3 <= (ROMDT == 8'hF3);
	if (ROMEN && (ROMAD == 25'h60001) && saw_ops_f3 && (ROMDT == 8'h31))
		has_opcode_roms <= 1'b1;
	// Do NOT force has_opcode_roms from SYSMODE[7]/opcode_split`).
	// Bit 7 is also "swap trig1/trig2" on System 1 sets (Wonder Boy 0x84,
	// Bull Fight 0x80, Mister Viking 0x86, …). Forcing opcode BRAM/PSRAM
	// on those titles made M1 fetches read empty ops → black screen after
	// the wbmlb PSRAM work. Opcode-split sets (wbmlb) are detected via
	// F3 31 at $60000 above.
	if (ROMEN & `EN_KEY)
		has_mc8123_key <= has_mc8123_key | ~(!ROMDT);
end

wire [1:0] cpu_bank = {system2 ? VIDMD[3] : VIDMD[6],VIDMD[2]};

assign ops_bank_req  = has_opcode_roms & cpu_m1 & cpu_cs_mrom8;
assign ops_bank_addr = {cpu_bank, CPUAD[13:0]};

wire ops_stall = ops_bank_req & ~ops_bank_ready;
wire CPUCL_EN = CLK3M_EN & ~ops_stall & PAUSE_N;

Z80IP maincpu(
	.reset(RESET), .clk(CLK40M), .clk_en(CPUCL_EN),
	.adr(cpu_ad), .data_in(CPUDI), .data_out(CPUDO),
	.m1(cpu_m1), .mx(cpu_mreq), .ix(cpu_iorq), .rd(_cpu_rd), .wr(_cpu_wr),
	.intreq(VBLK), .nmireq(1'b0), .wait_n(1'b1)
);

assign CPUWR = _cpu_wr & cpu_mreq;

wire       cpu_cs_port;
wire [7:0] cpu_rd_port;
SEGASYS1_IPORT port(CPUAD,cpu_iorq, INP0,INP1,INP2, DSW0,DSW1, cpu_cs_port,cpu_rd_port);

wire  [7:0]  cpu_rd_mrom0_prg, cpu_rd_mrom0_ops, cpu_rd_mrom8, cpu_rd_mc8123;
wire [14:0]  rad;
wire  [7:0]  rdt;
wire [12:0]  key_a;
wire  [7:0]  key_d;

DLROM #(15,8) rom0_prg(CLK40M, has_mc8123_key ? CPUAD : rad, rdt,
                       ROMCL,ROMAD,ROMDT,ROMEN & `EN_MCPU0_PRG);
DLROM #(16,8) rom8_prg(CLK40M, {cpu_bank,CPUAD[13:0]}, cpu_rd_mrom8,
                       ROMCL,ROMAD,ROMDT,ROMEN & `EN_MCPU8_PRG);

// Shared 32KB: low opcodes (wbmlb @ $60000) OR MC8123 keys (@ $5a000).
wire        shared_dl = ROMEN & (`EN_MCPU0_OPS | `EN_KEY);
wire [14:0] shared_dl_ad = `EN_KEY ? {2'b00, ROMAD[12:0]} : ROMAD[14:0];
wire [14:0] shared_rd_ad = has_opcode_roms ? CPUAD[14:0] : {2'b00, key_a};
wire  [7:0] shared_dout;
DLROM #(15,8) rom_shared(CLK40M, shared_rd_ad, shared_dout,
                         ROMCL, shared_dl_ad, ROMDT, shared_dl);
assign cpu_rd_mrom0_ops = shared_dout;
assign key_d = shared_dout;

wire [7:0] cpu_rd_mrom8_ops = ops_bank_dout;

SEGASYS1_PRGDEC decr(AXSCL,cpu_m1,CPUAD,cpu_rd_mrom0_prg, rad,rdt, ROMCL,ROMAD,ROMDT,ROMEN);
MC8123_rom_decrypt mc8123_decrypt(CLK40M, cpu_m1, CPUAD, cpu_rd_mc8123,
                                 !CPUAD[15] ? rdt : cpu_rd_mrom8, key_a, key_d);

wire [7:0] cpu_rd_mram;
wire       cpu_cs_mram = (CPUAD[15:12] == 4'b1100) & cpu_mreq;

dpram #(.aWidth(12),.dWidth(8)) mainram(
	.clk_a(CLK40M), .addr_a(CPUAD[11:0]), .we_a(cpu_cs_mram & CPUWR),
	.d_a(CPUDO), .q_a(cpu_rd_mram),
	.clk_b(CLK40M), .addr_b(HSAD[11:0]), .we_b(HSWE), .d_b(HSDI), .q_b(HSDO)
);

wire cpu_cs_sreq = ((CPUAD[7:0] == 8'h14)|(CPUAD[7:0] == 8'h18)) & cpu_iorq;
wire cpu_cs_vidm = ((CPUAD[7:0] == 8'h15)|(CPUAD[7:0] == 8'h19)) & cpu_iorq;
wire cpu_cs_sctl = (CPUAD[7:0] == 8'h16) & cpu_iorq;
wire cpu_cs_1c = (CPUAD[7:0] == 8'h1c) & cpu_iorq;
wire cpu_cs_22 = (CPUAD[7:0] == 8'h22) & cpu_iorq;
wire cpu_cs_23 = (CPUAD[7:0] == 8'h23) & cpu_iorq;
wire cpu_cs_24 = (CPUAD[7:0] == 8'h24) & cpu_iorq;

reg [7:0] nobb_protection;
always @(posedge CLK40M or posedge RESET) begin
	if (RESET) begin
		VIDMD <= 0; SNDRQ <= 0; SNDNO <= 0; SNDCTL <= 0; nobb_protection <= 0;
	end else begin
		if (cpu_cs_vidm & _cpu_wr) VIDMD <= CPUDO;
		if (cpu_cs_sctl & _cpu_wr) SNDCTL <= CPUDO;
		SNDRQ <= cpu_cs_sreq & _cpu_wr;
		if (cpu_cs_sreq & _cpu_wr) SNDNO <= CPUDO;
		if (cpu_cs_24 & _cpu_wr) nobb_protection <= CPUDO;
	end
end

dataselector10 mcpudisel(
	CPUDI,
	VIDCS & cpu_mreq, VIDDO,
	cpu_cs_1c, 8'h80,
	cpu_cs_22, 8'h00,
	cpu_cs_23, nobb_protection,
	cpu_cs_vidm, VIDMD,
	cpu_cs_sctl, SNDCTL,
	cpu_cs_port, cpu_rd_port,
	cpu_cs_mram, cpu_rd_mram,
	cpu_cs_mrom0, has_mc8123_key ? cpu_rd_mc8123 : (has_opcode_roms & cpu_m1) ? cpu_rd_mrom0_ops : cpu_rd_mrom0_prg,
	cpu_cs_mrom8, has_mc8123_key ? cpu_rd_mc8123 : (has_opcode_roms & cpu_m1) ? cpu_rd_mrom8_ops : cpu_rd_mrom8,
	8'hFF
);

endmodule


module SEGASYS1_IPORT
(
	input [15:0] CPUAD, input CPUIO,
	input [7:0] INP0, INP1, INP2, DSW0, DSW1,
	output DV, output [7:0] OD
);
wire cs_port1 =  (CPUAD[4:2] == 3'b0_00) & CPUIO;
wire cs_port2 =  (CPUAD[4:2] == 3'b0_01) & CPUIO;
wire cs_portS =  (CPUAD[4:2] == 3'b0_10) & CPUIO;
wire cs_portA =  (CPUAD[4:2] == 3'b0_11) & ~CPUAD[0] & CPUIO;
wire cs_portB =(((CPUAD[4:2] == 3'b0_11) &  CPUAD[0]) | (CPUAD[4:2] == 3'b1_00)) & CPUIO;
wire [7:0] inp;
dataselector5 dsel(inp, cs_port1,INP0, cs_port2,INP1, cs_portS,INP2, cs_portA,DSW0, cs_portB,DSW1, 8'hFF);
assign DV = cs_port1|cs_port2|cs_portS|cs_portA|cs_portB;
assign OD = inp;
endmodule
