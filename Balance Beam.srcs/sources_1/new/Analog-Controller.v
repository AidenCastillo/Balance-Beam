`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: analog_stick
// Reads one joystick axis through the XADC (VAUX2, via xadc_wiz_0), tracks the
// rest position, and converts the deflection into a servo PWM width in clk ticks.
//
// Hardware: stick VRX -> 3 x 2.2k in series -> seperate wire -> JXADC pin 3 (VRx),
//            -> 2.2k -> wire that goes to  GND (+100 nF), JXADC pin 9 (VRx_n) -> GND,
//           stick +5V pin -> board 3.3V, stick GND -> board GND.
//
// Center: 0 = rest position is re-captured every clock (leave stick untouched)
//              1 = rest position is frozen (stick is live)
//////////////////////////////////////////////////////////////////////////////////
module analog_stick #(
    parameter [11:0]        Center       = 12'd1689,  // True rest value (~0.4125V on 1.0V XADC)
    parameter               AUTO_CENTER  = 1'b1,      // 1 = capture rest value while hold_center = 0
    parameter [11:0]        Deadzone     = 12'd60,    // Ignore small ADC noise around rest
    parameter signed [17:0] Stick_Max    = 18'sd30000,// Max PWM offset in clk ticks
    parameter signed [17:0] Gain_Pos     = 18'sd20,   // Gain above center
    parameter signed [17:0] Gain_neg     = 18'sd20,   // Gain below center
    parameter               Opposite_dir = 1'b1,      // 1 = compensates for swapped B16(N)/B17(P) in .xdc
    parameter [31:0]        PWM_CENTER   = 32'd150_000// Matches BBa.v level beam center (1.5 ms)
)(
    input  wire        clk100,
    input  wire        hold_center,   // connect to sw[15]
    input  wire        vauxp,         // VRx   (JXADC pin 3)
    input  wire        vauxn,         // VRx_n (JXADC pin 9)
    output reg  [11:0] x_axis,        // raw 12-bit ADC value (for debug display)
    output wire [31:0] stick_pwm      // PWM width in clk100 ticks
);

    initial x_axis = Center;

    // XADC Instance
    wire [15:0] xadc_output;
    wire        xadc_ready;
    wire        xadc_eoc;
    wire [15:0] aux_p = {13'b0, vauxp, 2'b0}; // VAUXP2
    wire [15:0] aux_n = {13'b0, vauxn, 2'b0}; // VAUXN2

    XADC #(
        .INIT_40(16'h0012), // Continuous sampling on VAUX2 (channel 18)
        .INIT_41(16'h3100), // Single-channel mode, alarms disabled
        .INIT_42(16'h0400)  // ADCCLK = clk100 / 4 = 25 MHz
    ) XADC_INST (
        .DADDR       (7'h12),
        .DCLK        (clk100),
        .DEN         (xadc_eoc),
        .DI          (16'h0000),
        .DWE         (1'b0),
        .RESET       (1'b0),
        .VAUXP       (aux_p),
        .VAUXN       (aux_n),
        .VP          (1'b0),
        .VN          (1'b0),
        .DO          (xadc_output),
        .DRDY        (xadc_ready),
        .EOC         (xadc_eoc),
        .EOS         (),
        .BUSY        (),
        .CHANNEL     (),
        .OT          (),
        .ALM         (),
        .JTAGBUSY    (),
        .JTAGLOCKED  (),
        .JTAGMODIFIED(),
        .MUXADDR     (),
        .CONVST      (1'b0),
        .CONVSTCLK   (1'b0)
    );

    always @(posedge clk100)
        if (xadc_ready) x_axis <= xadc_output[15:4];   // top 12 bits are the sample

    //Rest position 
    // Stick is set back at the center when PWM is set
    reg [11:0] stick_center = Center;
    always @(posedge clk100)
        if (AUTO_CENTER && !hold_center) stick_center <= x_axis;

    // Scaling
    wire signed [13:0] stick_delta = $signed({2'b00, x_axis}) - $signed({2'b00, stick_center});
    wire        [13:0] stick_total = stick_delta[13] ? -stick_delta : stick_delta;

    // Each direction has its own gain because the travel depends on direction
    wire signed [17:0] stick_gain   = stick_delta[13] ? Gain_neg : Gain_Pos;
    wire signed [17:0] stick_scaled = (stick_total < Deadzone) ? 18'sd0 : (stick_delta * stick_gain);
    wire signed [17:0] stick_clamp  = (stick_scaled >  Stick_Max) ?  Stick_Max :
                                      (stick_scaled < -Stick_Max) ? -Stick_Max : stick_scaled;
    wire signed [17:0] stick_dir    = Opposite_dir ? -stick_clamp : stick_clamp;

    wire signed [32:0] pwm_full = $signed({1'b0, PWM_CENTER}) + stick_dir;
    assign stick_pwm = pwm_full[31:0];

endmodule
