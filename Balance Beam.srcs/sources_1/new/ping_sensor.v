`timescale 1ns / 1ps

module ping_sensor #(
    parameter [31:0] TRIG_TICKS   = 32'd1_000,    // 10 us @ 100 MHz
    parameter [31:0] WINDOW_TICKS = 32'd6_000_000 // 60 ms cycle @ 100 MHz
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        echo,
    output reg         trig = 1'b0,
    output reg  [31:0] echo_ticks = 32'd0,
    output reg         sample_valid = 1'b0
);

    reg echo_1 = 1'b0, echo_2 = 1'b0;
    reg [31:0] count = 32'd0;
    reg [31:0] accum = 32'd0;

    always @(posedge clk) begin
        echo_1 <= echo;
        echo_2 <= echo_1;

        if (rst) begin
            trig         <= 1'b0;
            count        <= 32'd0;
            accum        <= 32'd0;
            echo_ticks   <= 32'd0;
            sample_valid <= 1'b0;
        end else if (count < TRIG_TICKS) begin
            trig         <= 1'b1;
            accum        <= 32'd0;
            sample_valid <= 1'b0;
            count        <= count + 32'd1;
        end else if (count < WINDOW_TICKS) begin
            trig         <= 1'b0;
            sample_valid <= 1'b0;
            if (echo_2) accum <= accum + 32'd1;
            count        <= count + 32'd1;
        end else begin
            trig         <= 1'b0;
            echo_ticks   <= accum;
            sample_valid <= 1'b1;
            count        <= 32'd0;
        end
    end

endmodule
