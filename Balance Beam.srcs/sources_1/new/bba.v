`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: UTSA
// Engineer: Morton
// 
// Create Date: 11/08/2024 02:33:37 PM

//////////////////////////////////////////////////////////////////////////////////

module BBa(
    input clk100,
    input CPU_RESETN,
    input [15:0] sw,
    input btnc,
    input btnl,
    input btnr,
    input Echo,
    input VRx,
    input VRx_n,
    input UART_TXD_IN,
    output UART_TXD,
    output PWM,
    output Trig,
    output reg [7:0] LED,
    output  [7:0] seg,
    output  [7:0] disp,
    output [3:0] VGA_R, VGA_G, VGA_B,
    output VGA_HS, VGA_VS
);

    `include "bcd_utils.vh"

    localparam CLKS_PER_BIT = 10417;
    localparam [31:0] TICKS_PER_CM = 32'd5800;
    localparam [31:0] SAFE_MIN_TICKS = 32'd11600;  // 2.0 cm (2 * 5800)
    localparam [31:0] SAFE_MAX_TICKS = 32'd330600; // 57.0 cm (57 * 5800)
    localparam [31:0] MIN_VALID_TICKS = 32'd5800; //~ 0cm minimum range
    localparam [31:0] MAX_VALID_TICKS = 32'd350000;// 60cm MAX range
    localparam [31:0] SETPOINT_TICKS = 32'd171100; // Fallback: ~29.5cm center point (Needs to not change as it is the main center point value)

    // Servo constants
    localparam [63:0]  PWM_CENTER      = 64'd150_000;
    localparam [63:0]  PWM_TILT_NEAR   = 64'd120_000;
    localparam [63:0]  PWM_TILT_FAR    = 64'd180_000;
    localparam [63:0]  PWM_PID_MIN     = 64'd140_000;
    localparam [63:0]  PWM_PID_MAX     = 64'd160_000;

    // Integral Anti-Windup Limits
    localparam signed [32:0] I_ZONE_TICKS = 33'sd87000; // Only integrate within +/- 15 cm
    localparam signed [39:0] I_ACCUM_MAX  = 40'sd2_500_000; // Max integrator windup

    // UART
    wire        uart_set_target;
    wire [31:0] uart_target_ticks;

    localparam [3:0] S_WAIT_SAMPLE = 4'h0,
                     S_CALIB_OR_GO = 4'h1,
                     S_CALC_ERROR  = 4'h2,
                     S_CALC_P      = 4'h3,
                     S_CALC_D      = 4'h4,
                     S_SUM_PWM     = 4'h5,
                     S_CLAMP_OUT   = 4'h6;

    wire reset_pulse;
    wire btnr_press;
    wire btnl_press;
    wire sys_reset = !CPU_RESETN || reset_pulse;

    wire [31:0] RPeriod;
    wire sensor_valid;
    reg sensor_valid_d = 1'b0;
    wire sensor_pulse = sensor_valid && !sensor_valid_d;

   
    // Echo timing is 58us / 10ns = 5800 Ticks = 1cm
    reg [31:0] MIN_DIST_TICKS = SAFE_MIN_TICKS;   // Fallback: ~2cm in clock cycles (2 * 5800) (TICKS were measured  by another an extra 10)
    reg [31:0] MAX_BOUND_TICKS = SAFE_MAX_TICKS; // Fallback: ~57cm in clock cycles (57 * 5800)
    reg [31:0] Modified_TICKS = SETPOINT_TICKS;

    // Oscillation Mode Settings (Controlled by sw[14])
    localparam [31:0] OSC_MIN_TICKS   = 32'd58000;   // 10.0 cm (10 * 5800)
    localparam [31:0] OSC_MAX_TICKS   = 32'd284200;  // 49.0 cm (49 * 5800)
    localparam [31:0] OSC_STEP_TICKS  = 32'd464;     // 0.08 cm step per update
    localparam [31:0] OSC_UPDATE_DIV  = 32'd1_000_000; // 10 ms per step (8.0 cm/sec)


    reg [31:0] osc_timer = 32'd0;
    reg        osc_dir   = 1'b1; // 1 = moving up (far), 0 = moving down (near)

    
    // Ball movement
    reg [7:0] Row_counter = 8'd10; // Amount of movement needed to set the ball midpoint
    reg center = 0; // ball Midpoint
    reg [7:0] Row = 0;
    
    

    reg [3:0] state = S_WAIT_SAMPLE;
    reg [31:0] calib_timer = 0;
    reg [3:0]  boot_state = 0;
    reg [63:0] calib_pwm_output = 64'd150_000; // Center
    reg        calibration_done = 0;

    reg [63:0] pid_pwm_input = 64'd150_000;

    reg [31:0] Kp_scaled = 32'd030; // Equivalent to Kp = 0.25 (scaled by 256)
    reg [31:0] Ki_scaled = 32'd004;
    reg [31:0] Kd_scaled = 32'd090; // incremented kd to not let ball overshoot (Still updating values, temporary fix) 

    wire uart_set_kp;
    wire uart_set_ki;
    wire uart_set_kd;
    wire [31:0] uart_gain_val;
    
    reg signed [32:0] error;
    reg signed [64:0] p_term;

    reg signed [39:0] i_accumulator;
    reg signed [32:0] i_term;

    reg signed [64:0] d_term;
    reg signed [32:0] last_error;
    reg signed [32:0] error_diff;
    reg signed [32:0] total_err; //Error value being stored
    

    reg signed [64:0] target_pwm;
    
    
    //Analog Controller
    wire [11:0] x_axis;
    wire [31:0] stick_pwm;

    analog_stick STICK (
        .clk100      (clk100),
        .hold_center (sw[15]),
        .vauxp       (VRx),
        .vauxn       (VRx_n),
        .x_axis      (x_axis),
        .stick_pwm   (stick_pwm)
    );
    
    wire [63:0] active_internal_drive = (!calibration_done) ? calib_pwm_output : pid_pwm_input;
    wire [63:0] multiplexed_pwm_input = (sw[15] == 1'b1) ? {32'd0, stick_pwm} : active_internal_drive;
    
    uart_telemetry_link u_uart_link (
        .clk              (clk100),
        .rst_n            (CPU_RESETN),
        .rx_serial        (UART_TXD_IN),
        .tx_serial        (UART_TXD),
        .send_telemetry   (sensor_valid),
        .boot_state       (boot_state),
        .calibration_done (calibration_done),
        .echo_ticks       (RPeriod),
        .target_ticks     (Modified_TICKS),
        .active_pwm       (multiplexed_pwm_input[31:0]),
        .target_valid     (uart_set_target),
        .target_ticks_out (uart_target_ticks),
        .kp_valid         (uart_set_kp),
        .ki_valid         (uart_set_ki),
        .kd_valid         (uart_set_kd),
        .gain_out         (uart_gain_val)
    );

    ping_sensor u_sensor (
        .clk          (clk100),
        .rst          (reset_pulse),
        .echo         (Echo),
        .trig         (Trig),
        .echo_ticks   (RPeriod),
        .sample_valid (sensor_valid)
    );

    ///---------Moving Ball Center
    button_pulse BR (.clk100(clk100), .button(btnr), .pulse(btnr_press));
    button_pulse BL (.clk100(clk100), .button(btnl), .pulse(btnl_press));
    button_pulse BC (.clk100(clk100), .button(btnc), .pulse(reset_pulse));


    vga_wrapper u_vga (
        .clk100         (clk100),
        .rst_n          (CPU_RESETN),
        .sample_trigger (sensor_valid),
        .echo_ticks     (RPeriod),
        .target_ticks   (Modified_TICKS),
        .VGA_R          (VGA_R),
        .VGA_G          (VGA_G),
        .VGA_B          (VGA_B),
        .VGA_HS         (VGA_HS),
        .VGA_VS         (VGA_VS)
    );

    PWM_Gen IN105 (.clk100(clk100), .Input(multiplexed_pwm_input), .PWM_Pulse(PWM));

    telemetry_display #(
        .ECHO_MIN_VALID  (MIN_VALID_TICKS),
        .ECHO_MAX_VALID  (MAX_VALID_TICKS),
        .ANGLE_CALIB_Q16 (16'sd982)
    ) u_display (
        .clk100       (clk100),
        .sample_valid (sensor_valid),
        .echo_ticks   (RPeriod),
        .active_pwm   (multiplexed_pwm_input[31:0]),
        .seg          (seg),
        .disp         (disp)
    );
    
    //Have an error where ball was stuck when midpoint is changed, need to set recalibration

    always @(posedge clk100) begin
        if (reset_pulse || !calibration_done) begin
            // BTNC pressed or still calibrating: original center target
            Modified_TICKS <= SETPOINT_TICKS;
        end
        else if (sw[14]) begin
            // Oscillating Target Mode
            if (osc_timer >= OSC_UPDATE_DIV) begin
                osc_timer <= 32'd0;
                if (osc_dir) begin
                    // Sweeping up toward far end
                    if (Modified_TICKS + OSC_STEP_TICKS >= OSC_MAX_TICKS) begin
                        Modified_TICKS <= OSC_MAX_TICKS;
                        osc_dir        <= 1'b0;
                    end else begin
                        Modified_TICKS <= Modified_TICKS + OSC_STEP_TICKS;
                    end
                end else begin
                    // Sweeping down toward near end
                    if (Modified_TICKS <= OSC_MIN_TICKS + OSC_STEP_TICKS) begin
                        Modified_TICKS <= OSC_MIN_TICKS;
                        osc_dir        <= 1'b1;
                    end else begin
                        Modified_TICKS <= Modified_TICKS - OSC_STEP_TICKS;
                    end
                end
            end else begin
                osc_timer <= osc_timer + 32'd1;
            end
        end
        else if (uart_set_target) begin
            if (uart_target_ticks < MIN_DIST_TICKS)
                Modified_TICKS <= MIN_DIST_TICKS;
            else if (uart_target_ticks > MAX_BOUND_TICKS)
                Modified_TICKS <= MAX_BOUND_TICKS;
            else
                Modified_TICKS <= uart_target_ticks;
        end
        else if (btnr_press) begin // Increases setpoint by 1 cm up to 57.0 cm
            if (Modified_TICKS + TICKS_PER_CM <= MAX_BOUND_TICKS)
                Modified_TICKS <= Modified_TICKS + TICKS_PER_CM;
        end
        else if (btnl_press) begin // Decreases setpoint by 1 cm down to 2.0 cm
            if (Modified_TICKS >= MIN_DIST_TICKS + TICKS_PER_CM)
                Modified_TICKS <= Modified_TICKS - TICKS_PER_CM;
        end
    end

    
    always @(posedge clk100) begin
        if (reset_pulse) begin
            Kp_scaled <= 32'd30;
            Ki_scaled <= 32'd4;
            Kd_scaled <= 32'd90;
        end else begin
            if (uart_set_kp) Kp_scaled <= uart_gain_val;
            if (uart_set_ki) Ki_scaled <= uart_gain_val;
            if (uart_set_kd) Kd_scaled <= uart_gain_val;
        end
    end


    // Main state machine
    always @(posedge clk100) begin
        sensor_valid_d <= sensor_valid;
        //Resets entire ball location along with the changed values
        if (reset_pulse) begin
            state            <= S_WAIT_SAMPLE;
            calibration_done <= 1'b0;
            boot_state       <= 4'd0;
            calib_timer      <= 32'd0;
            calib_pwm_output <= PWM_CENTER;
            MIN_DIST_TICKS   <= SAFE_MIN_TICKS;
            MAX_BOUND_TICKS  <= SAFE_MAX_TICKS;

            pid_pwm_input    <= PWM_CENTER;
            last_error       <= 33'sd0;
            i_accumulator    <= 40'sd0;
            error            <= 33'sd0;
            Row              <= 8'd0;
            center           <= 1'b0;
        end else begin
            case (state)
                S_WAIT_SAMPLE: begin // init trigger
                    if (sensor_pulse)
                        state <= S_CALIB_OR_GO;
                end

                S_CALIB_OR_GO: // calibration, then hand off to control
                    if (!calibration_done) begin
                        case (boot_state)
                            4'd0: begin
                                calib_pwm_output <= PWM_TILT_NEAR; // Tilt toward sensor
                                if (calib_timer >= 32'd400_000_000) begin
                                    calib_timer <= 32'd0;
                                    boot_state  <= 4'd1;
                                end else begin
                                    calib_timer <= calib_timer + 32'd6_000_000;
                                end
                            end
                            4'd1: begin
                                if (RPeriod > MIN_VALID_TICKS && RPeriod < MAX_VALID_TICKS)
                                    MIN_DIST_TICKS <= RPeriod + TICKS_PER_CM;
                                else
                                    MIN_DIST_TICKS <= SAFE_MIN_TICKS;
                                calib_timer <= 32'd0;
                                boot_state  <= 4'd2;
                            end
                            4'd2: begin
                                calib_pwm_output <= PWM_TILT_FAR; // Tilt away from sensor
                                if (calib_timer >= 32'd400_000_000) begin
                                    calib_timer <= 32'd0;
                                    boot_state  <= 4'd3;
                                end else begin
                                    calib_timer <= calib_timer + 32'd6_000_000;
                                end
                            end
                            4'd3: begin
                                if (RPeriod > MIN_VALID_TICKS && RPeriod < MAX_VALID_TICKS)
                                    MAX_BOUND_TICKS <= RPeriod - TICKS_PER_CM;
                                else
                                    MAX_BOUND_TICKS <= SAFE_MAX_TICKS;
                                calib_timer <= 32'd0;
                                boot_state  <= 4'd4;
                            end
                            4'd4: begin
                                calib_pwm_output <= PWM_CENTER; // Level beam
                                // Fallback to safe bounds if calibration readings were invalid/inverted
                                if (MIN_DIST_TICKS >= MAX_BOUND_TICKS) begin
                                    MIN_DIST_TICKS  <= SAFE_MIN_TICKS;
                                    MAX_BOUND_TICKS <= SAFE_MAX_TICKS;
                                end
                                calib_timer <= 32'd0;
                                boot_state  <= 4'd5;
                            end
                            4'd5: begin
                                if (calib_timer >= 32'd100_000_000) begin
                                    calibration_done <= 1'b1;
                                    calib_timer      <= 32'd0;
                                end else begin
                                    calib_timer <= calib_timer + 32'd6_000_000;
                                end
                            end
                            default: boot_state <= 4'd0;
                        endcase
                        state <= S_WAIT_SAMPLE;
                    end
                    else state <= S_CALC_ERROR;
            
                // ---- Extra cases to keep the ball to be measuring----
                S_CALC_ERROR: begin                       // error = setpoint - position
                    if (RPeriod > MIN_VALID_TICKS && RPeriod < MAX_VALID_TICKS) begin
                        error <= $signed({1'b0, Modified_TICKS}) - $signed({1'b0, RPeriod});
                        state <= S_CALC_P;
                    end
                    else state <= S_WAIT_SAMPLE;       // Error:re-measure entirely
                end

                S_CALC_P: begin
                    p_term     <= (error * $signed({1'b0, Kp_scaled})) >>> 8;
                    error_diff <= error - last_error;
                    total_err    <= error[32] ? -error : error;  //Will store the value if the 32bit is 1 or 0
                    // Conditional Integration with Anti-Windup Clamping
                    if (error > -I_ZONE_TICKS && error < I_ZONE_TICKS) begin
                        if (i_accumulator + error > I_ACCUM_MAX)
                            i_accumulator <= I_ACCUM_MAX;
                        else if (i_accumulator + error < -I_ACCUM_MAX)
                            i_accumulator <= -I_ACCUM_MAX;
                        else
                            i_accumulator <= i_accumulator + error;
                    end else begin
                        i_accumulator <= 40'sd0;
                    end
                    state  <= S_CALC_D;
                end

                S_CALC_D: begin
                    d_term    <= (error_diff * $signed({1'b0, Kd_scaled})) >>> 8;
                    i_term    <= (i_accumulator * $signed({1'b0, Ki_scaled})) >>> 12;
                    state <= S_SUM_PWM;
                end

                S_SUM_PWM: begin
                    target_pwm <= $signed(65'd150_000) + p_term + i_term + d_term;
                    state  <= S_CLAMP_OUT;
                end

                S_CLAMP_OUT: begin                       // clamp, remember error, check center(updated clamp)
                    if (target_pwm > $signed(65'd160_000))      pid_pwm_input <= 64'd160_000;
                    else if (target_pwm < $signed(65'd140_000)) pid_pwm_input <= 64'd140_000;
                    else                                        pid_pwm_input <= target_pwm[63:0];

                    last_error <= error;

                    if (total_err < $signed({1'b0, 32'd5800})) begin
                        if (Row < Row_counter) Row <= Row + 1;
                    end
                    else Row <= 0;
                    center <= (Row >= Row_counter);

                    state <= 4'h0;            // measure again
                end

                default: state <= 4'h0;
            endcase
        end
    end
endmodule
