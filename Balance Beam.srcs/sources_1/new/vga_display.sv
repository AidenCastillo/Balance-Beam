`timescale 1ns / 1ps

module vga_display #(
    parameter BANNER = "GROUP 17 : KAMERON T : AIDEN C : LIZETH R : MARCO G : SYED M"
)(
    input wire pixel_clk,
    input wire reset,
    input wire sample_valid,
    input wire [31:0] echo_ticks,
    input wire [31:0] target_ticks,
    output reg [3:0] red, green, blue,
    output reg hsync, vsync
);
    localparam BANNER_CHARS = $bits(BANNER) / 8;
    localparam BANNER_PIXELS = BANNER_CHARS * 8;

    localparam SCROLL_PIXELS = BANNER_PIXELS + 640;
    localparam SCROLL_BITS = $clog2(SCROLL_PIXELS + 640);

    reg [9:0] x, y;
    reg [SCROLL_BITS-1:0] scroll;
    reg frame_valid;
    reg [31:0] frame_echo, frame_target;

    always @(posedge pixel_clk) begin
        if (reset) begin
            x <= 0;
            y <= 0;
            scroll <= BANNER_PIXELS;
            frame_valid <= 0;
            frame_echo <= 0;
            frame_target <= 0;
        end else if (x == 799) begin
            x <= 0;
            if (y == 524) begin
                y <= 0;
                scroll <= (scroll == SCROLL_PIXELS - 1) ? 0 : scroll + 1'b1;
                frame_valid <= sample_valid;
                frame_echo <= echo_ticks;
                frame_target <= target_ticks;
            end else begin
                y <= y + 1'b1;
            end
        end else begin
            x <= x + 1'b1;
        end
    end

    wire [SCROLL_BITS-1:0] banner_sum = scroll + x;
    wire [SCROLL_BITS-1:0] banner_x = (banner_sum >= SCROLL_PIXELS)
                                    ? banner_sum - SCROLL_PIXELS : banner_sum;
    wire ticker = y[9:4] == 6'd15;
    wire [6:0] column = x[9:3];
    wire [10:0] banner_column = banner_x >> 3;
    reg [6:0] character;

    function [6:0] hex_digit(input [3:0] digit);
        hex_digit = digit < 10 ? 7'h30 + digit : 7'h37 + digit;
    endfunction

    localparam [127:0] TITLE = "BALANCE BEAM VGA";
    localparam [127:0] ECHO_LABEL = "ECHO TICKS   0x ";
    localparam [127:0] TARGET_LABEL = "TARGET TICKS 0x ";

    always @* begin
        character = " ";
        if (ticker) begin
            if (banner_x < BANNER_PIXELS)
                character = BANNER[(BANNER_CHARS - 1 - banner_column) * 8 +: 7];
        end else if (column >= 4 && column < 20) begin
            case (y[9:4])
                6'd3: character = TITLE[(19 - column) * 8 +: 7];
                6'd6: character = ECHO_LABEL[(19 - column) * 8 +: 7];
                6'd8: character = TARGET_LABEL[(19 - column) * 8 +: 7];
                default: character = " ";
            endcase
        end else if (column >= 20 && column < 28) begin
            case (y[9:4])
                6'd6: character = frame_valid ? hex_digit(frame_echo[(27 - column) * 4 +: 4]) : "?";
                6'd8: character = frame_valid ? hex_digit(frame_target[(27 - column) * 4 +: 4]) : "?";
                default: character = " ";
            endcase
        end
    end

    wire [7:0] glyph;
    font_rom font(pixel_clk, character, y[3:0], glyph);

    reg [2:0] glyph_x;
    reg active_d, ticker_d, hs_d, vs_d;
    always @(posedge pixel_clk) begin
        if (reset) begin
            glyph_x <= 0;
            {active_d, ticker_d, hs_d, vs_d} <= 4'b0011;
            {red, green, blue} <= 12'h000;
            {hsync, vsync} <= 2'b11;
        end else begin

            glyph_x <= ticker ? banner_x[2:0] : x[2:0];
            active_d <= x < 640 && y < 480;
            ticker_d <= ticker;
            hs_d <= !(x >= 656 && x < 752);
            vs_d <= !(y >= 490 && y < 492);

            {hsync, vsync} <= {hs_d, vs_d};
            if (!active_d)
                {red, green, blue} <= 12'h000;
            else if (glyph[7 - glyph_x])
                {red, green, blue} <= ticker_d ? 12'hFD6 : 12'hDFF;
            else
                {red, green, blue} <= ticker_d ? 12'h135 : 12'h012;
        end
    end
endmodule
