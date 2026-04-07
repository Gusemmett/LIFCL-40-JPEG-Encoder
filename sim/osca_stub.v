`timescale 1ns / 1ps
// osca_stub.v — Simulation stub for Lattice OSCA clock primitive
// Generates ~19 MHz clock (52ns period) to match hardware behavior

module OSCA (
    input  wire HFOUTEN,
    input  wire HFSDSCEN,
    output wire HFCLKOUT,
    output wire LFCLKOUT,
    output wire HFCLKCFG,
    output wire HFSDCOUT
);
    parameter HF_CLK_DIV = "24";
    parameter HF_OSC_EN = "ENABLED";
    parameter LF_OUTPUT_EN = "DISABLED";

    reg osc = 0;
    always #26 osc = ~osc;  // ~19.2 MHz

    assign HFCLKOUT = osc;
    assign LFCLKOUT = 1'b0;
    assign HFCLKCFG = 1'b0;
    assign HFSDCOUT = 1'b0;

endmodule
