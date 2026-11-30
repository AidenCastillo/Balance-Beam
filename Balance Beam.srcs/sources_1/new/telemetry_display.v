`timescale 1ns / 1ps

module telemetry_display #(
    parameter [31:0] ECHO_MIN_VALID  = 32'd5800,   // ~1.0 cm
    parameter [31:0] ECHO_MAX_VALID  = 32'd350000, // ~60.3 cm
    parameter signed [15:0] ANGLE_CALIB_Q16 = 16'sd982
) (
    input  wire        clk100,
    input  wire        sample_valid, // Pulse high when new echo_ticks is ready (State == 4'h2)
    input  wire [31:0] echo_ticks,
    input  wire [31:0] active_pwm,
    output wire [7:0]  seg,
    output wire [7:0]  disp
);

    `include "bcd_utils.vh"
    reg [31:0] valid_echo_ticks = 32'd0;

    always @(posedge clk100) begin
        if (sample_valid && (echo_ticks > ECHO_MIN_VALID) && (echo_ticks < ECHO_MAX_VALID))
            valid_echo_ticks <= echo_ticks;
    end

    // mm = ticks / 580 ~= (ticks * 7232) >> 22
    wire [31:0] tick_mm_mult = valid_echo_ticks[18:0] * 13'd7232;
    reg  [13:0] dist_mm      = 14'd0;

    always @(posedge clk100) begin
        dist_mm <= tick_mm_mult >> 22;
    end

    localparam [31:0] PWM_MIN = 32'd100_000;
    localparam [31:0] PWM_MAX = 32'd200_000;

    wire [31:0] clamped_pwm = (active_pwm < PWM_MIN) ? PWM_MIN :
                              (active_pwm > PWM_MAX) ? PWM_MAX : active_pwm;

    wire signed [18:0] pwm_offset = $signed({1'b0, clamped_pwm[17:0]}) - 19'sd150_000;

    reg signed [34:0] angle_raw = 35'sd0;
    reg        [13:0] angle_mag = 14'd0;
    reg               angle_neg = 1'b0;

    always @(posedge clk100) begin
        angle_raw <= (pwm_offset * ANGLE_CALIB_Q16) >>> 16;
        angle_neg <= angle_raw[34];
        angle_mag <= angle_raw[34] ? -angle_raw[13:0] : angle_raw[13:0];
    end

    reg [15:0] pos_bcd   = 16'd0;
    reg [15:0] angle_bcd = 16'd0;

    always @(posedge clk100) begin
        pos_bcd   <= bin2bcd14(dist_mm);
        angle_bcd <= bin2bcd14(angle_mag);
    end

    // Left 4 digits: sign, tens, ones, tenths -> -12.5
    // Right 4 digits: mm shown as cm with one decimal -> 29.5 cm
    // sign nib: E = '-', F = blank
    wire [3:0]  sign_digit  = angle_neg ? 4'hE : 4'hF;
    wire [31:0] display_bcd = {sign_digit, angle_bcd[11:0], pos_bcd};

    SSEG #(.DP_MASK(8'b0010_0010)) u_sseg (
        .seg    (seg),
        .disp   (disp),
        .clk100 (clk100),
        .BCD    (display_bcd)
    );

endmodule

module SSEG (seg,disp,clk100,BCD);
    input wire clk100;
    input wire [31:0] BCD;
    output reg [7:0]seg;
    output reg [7:0] disp;
    parameter DP_MASK = 8'h00;

    reg [3:0] Location = 0;
    reg [3:0] Digit =0; // saves the BCD

    initial begin
        seg = 8'b11111111;
        disp = 8'b11111111;
       
    end

    wire Clk_Multi; //clock
    CLK100MHZ_divider IN104(clk100, Clk_Multi);
//changed to case statement
    always@(*) begin
        case (Digit)
            4'h0: seg[6:0] = 7'b1000000;
            4'h1: seg[6:0] = 7'b1111001;
            4'h2: seg[6:0] = 7'b0100100;
            4'h3: seg[6:0] = 7'b0110000;
            4'h4: seg[6:0] = 7'b0011001;
            4'h5: seg[6:0] = 7'b0010010;
            4'h6: seg[6:0] = 7'b0000010;
            4'h7: seg[6:0] = 7'b1111000;
            4'h8: seg[6:0] = 7'b0000000;
            4'h9: seg[6:0] = 7'b0010000;
            4'hE: seg[6:0] = 7'b0111111;    // '-'
            default: seg[6:0] = 7'b1111111; // blank
        endcase
        end

always @(posedge Clk_Multi) begin
        Location <= Location + 1;
        disp   <= ~(8'b1 << Location[2:0]);
        Digit  <= BCD[{Location[2:0],2'b00} +: 4];
        seg[7] <= ~DP_MASK[Location[2:0]];   // active-low DP
    end
endmodule

// Clock Divider
module CLK100MHZ_divider(clk100, New_Clock);
    input wire clk100;      
    output reg New_Clock;     
    
    reg [31:0] count = 32'b00000000; 

    initial begin
        New_Clock = 0;
        count = 0;
    end

    always @(posedge clk100) begin
        count <= count + 1;   // Increment count
        if (count == 31'd10000) begin
            New_Clock <= ~New_Clock; // Toggle New Clock
            count <= 31'b0;       // Reset count
        end 
    end
endmodule
