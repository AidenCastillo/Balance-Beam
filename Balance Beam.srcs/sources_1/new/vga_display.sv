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
    `include "bcd_utils.vh"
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

    wire [31:0] echo_mult   = frame_echo[18:0] * 13'd7232;
    wire [31:0] target_mult = frame_target[18:0] * 13'd7232;

    wire [13:0] echo_mm   = (frame_echo > 32'd350000)   ? 14'd999 : echo_mult[31:22];
    wire [13:0] target_mm = (frame_target > 32'd350000) ? 14'd999 : target_mult[31:22];

    wire [15:0] echo_bcd   = bin2bcd14(echo_mm);
    wire [15:0] target_bcd = bin2bcd14(target_mm);

    function [6:0] dec_digit(input [3:0] digit);
        dec_digit = 7'h30 + digit;
    endfunction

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
        end else if (column >= 30 && column < 38) begin
            // conversion: "(XX.XCM)"
            // TODO: Add a decimal point and and () symbols.
            if (y[9:4] == 6'd6 || y[9:4] == 6'd8) begin
                case (column)
                    7'd30: character = "(";
                    7'd31: character = frame_valid ? dec_digit(y[9:4] == 6'd6 ? echo_bcd[11:8] : target_bcd[11:8]) : "?";
                    7'd32: character = frame_valid ? dec_digit(y[9:4] == 6'd6 ? echo_bcd[7:4]  : target_bcd[7:4])  : "?";
                    7'd33: character = ".";
                    7'd34: character = frame_valid ? dec_digit(y[9:4] == 6'd6 ? echo_bcd[3:0]  : target_bcd[3:0])  : "?";
                    7'd35: character = "C";
                    7'd36: character = "M";
                    7'd37: character = ")";
                    default: character = " ";
                endcase
            end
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


module vga_wrapper(
    input  wire        clk100,
    input  wire        rst_n,
    input  wire        sample_trigger,
    input  wire [31:0] echo_ticks,
    input  wire [31:0] target_ticks,
    output wire [3:0]  VGA_R,
    output wire [3:0]  VGA_G,
    output wire [3:0]  VGA_B,
    output wire        VGA_HS,
    output wire        VGA_VS
);
    wire pixel_clk, pixel_locked;
    clk_wiz_0 pixel_clock (
        .clk_in1(clk100), .reset(~CPU_RESETN),
        .clk_out1(pixel_clk), .locked(pixel_locked)
    );
    (* ASYNC_REG = "TRUE" *) reg [1:0] video_reset = 2'b11;
    always @(posedge pixel_clk or negedge pixel_locked) begin
        if (!pixel_locked)
            video_reset <= 2'b11;
        else
            video_reset <= {video_reset[0], 1'b0};
    end

    reg [63:0] sample_data = 0;
    reg sample_request = 0;
    reg sample_ack = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_sync = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] request_sync = 0;
    reg [63:0] pixel_sample = 0;
    reg pixel_sample_valid = 0;

    always @(posedge clk100) begin
        ack_sync <= {ack_sync[0], sample_ack};
        if (sample_trigger == 4'h2 && ack_sync[1] == sample_request) begin
            sample_data <= {echo_ticks, target_ticks};
            sample_request <= ~sample_request;
        end
    end

    always @(posedge pixel_clk) begin
        request_sync <= {request_sync[0], sample_request};
        if (request_sync[1] != sample_ack) begin
            pixel_sample <= sample_data;
            pixel_sample_valid <= 1'b1;
            sample_ack <= request_sync[1];
        end
    end

    vga_display video (
        .pixel_clk(pixel_clk), .reset(video_reset[1]),
        .sample_valid(pixel_sample_valid),
        .echo_ticks(pixel_sample[63:32]), .target_ticks(pixel_sample[31:0]),
        .red(VGA_R), .green(VGA_G), .blue(VGA_B),
        .hsync(VGA_HS), .vsync(VGA_VS)
    );

endmodule
