`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: analog_stick
// Reads one joystick axis through the XADC (VAUX2, via xadc_wiz_0), tracks the
// rest position, and converts the deflection into a servo PWM width in clk ticks.
//
// Hardware: stick VRX -> 3 x 2.2k in series -> junction -> JXADC pin 3 (VRx),
//           junction -> 2.2k -> GND (+100 nF), JXADC pin 9 (VRx_n) -> GND,
//           stick +5V pin -> board 3.3V, stick GND -> board GND.
//
// hold_center: 0 = rest position is re-captured every clock (leave stick untouched)
//              1 = rest position is frozen (stick is live)
//////////////////////////////////////////////////////////////////////////////////
module analog_stick #(
    parameter [11:0]        Center = 12'd930,   // fixed rest value of the stick (ADC counts)
    parameter               AUTO_CENTER    = 1'b0,      // 0 = use CENTER_DEFAULT always, 1 = re-capture while hold_center = 0
    parameter [11:0]        Deadzone       = 12'd40,    // ignore wobble around center (ADC counts)
    parameter signed [17:0] Stick_Max      = 18'sd40000,// max PWM offset in clk ticks
    parameter signed [17:0] Gain_Pos     = 18'sd20,   // gain when reading is above center (left travel, ~1520 counts)
    parameter signed [17:0] Gain_neg     = 18'sd32,   // gain when reading is below center (right travel, ~930 counts)
    parameter               Opposite_dir        = 1'b0,      // 1 = flip direction
    parameter [31:0]        PWM_CENTER     = 32'd157_000// 1.5 ms pulse at 100 MHz Up by 7000 tick because Beam wouldn't center properly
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

    xadc_wiz_0 XADC_INST (
        .daddr_in    (7'h12),          // VAUX2 result register
        .dclk_in     (clk100),
        .den_in      (xadc_eoc),
        .di_in       (16'h0000),
        .dwe_in      (1'b0),
        .vauxp2      (vauxp),
        .vauxn2      (vauxn),
        .busy_out    (),
        .channel_out (),
        .do_out      (xadc_output),
        .drdy_out    (xadc_ready),
        .eoc_out     (xadc_eoc),
        .eos_out     (),
        .vp_in       (1'b0),
        .vn_in       (1'b0),
        .reset_in    (1'b0)
    );

    always @(posedge clk100)
        if (xadc_ready) x_axis <= xadc_output[15:4];   // top 12 bits are the sample

    // ---------------- Rest position ----------------
    // Stick is set back at the center when PWM is set
    reg [11:0] stick_center = Center;
    always @(posedge clk100)
        if (AUTO_CENTER && !hold_center) stick_center <= x_axis;

    // ---------------- Scaling ----------------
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
