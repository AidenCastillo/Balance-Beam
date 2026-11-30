`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: UTSA
// Engineer: Morton
// 
// Create Date: 11/08/2024 02:33:37 PM

//////////////////////////////////////////////////////////////////////////////////

module BBa(clk100,sw,seg,disp,PWM,Trig,Echo, btnc, btnl,btnr, UART_TXD, UART_TXD_IN, LED, CPU_RESETN, VGA_R, VGA_G, VGA_B, VGA_HS, VGA_VS);
    input clk100;
    input [15:0] sw;
    output  [7:0] seg;
    output  [7:0] disp;
    output PWM;
    output Trig;
    input Echo;
    input btnc;
    input btnl;
    input btnr;
    input UART_TXD_IN;
    output UART_TXD;
    output reg [7:0] LED;
    input CPU_RESETN;
    output [3:0] VGA_R, VGA_G, VGA_B;
    output VGA_HS, VGA_VS;

    `include "bcd_utils.vh"

    localparam CLKS_PER_BIT = 10417;
    // UART
    wire       w_rx_dv;
    wire [7:0] w_rx_byte;
    wire       w_tx_active;
    wire       w_tx_done;

    uart_rx #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) u_rx (
        .i_clk       (clk100),
        .i_rst_n     (CPU_RESETN),
        .i_rx_serial (UART_TXD_IN),
        .o_rx_dv     (w_rx_dv),
        .o_rx_byte   (w_rx_byte)
    );

    // (Streams 8-Byte Frame every 60ms / 16.6 Hz
    reg        r_tx_dv   = 1'b0;
    reg [7:0]  r_tx_byte = 8'h00;
    reg [3:0]  tx_state  = 4'd0;
    reg [63:0] tx_packet = 64'd0;

    uart_tx #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) u_tx (
        .i_clk       (clk100),
        .i_rst_n     (CPU_RESETN),
        .i_tx_dv     (r_tx_dv),
        .i_tx_byte   (r_tx_byte),
        .o_tx_active (w_tx_active),
        .o_tx_serial (UART_TXD),
        .o_tx_done   (w_tx_done)
    );

    // Scale 100k-200k PWM down by 4 (>> 2) so it fits in 16 bits (25,000 - 50,000)
    wire [15:0] pwm_scaled_16 = multiplexed_pwm_input[17:2];

    always @(posedge clk100 or negedge CPU_RESETN) begin
        if (!CPU_RESETN) begin
            tx_state <= 4'd0;
            r_tx_dv  <= 1'b0;
        end else begin
            r_tx_dv <= 1'b0; // Default pulse low

            case (tx_state)
                4'd0: begin
                    if (State == 4'h2 && !w_tx_active) begin
                        tx_packet <= {
                            8'hAA,                                      // Byte 0: Sync Header
                            {boot_state, calibration_done, 3'b000},     // Byte 1: Status Flags
                            RPeriod[18:3],                              // Bytes 2-3: Actual Ball Ticks / 8
                            Modified_TICKS[18:3],                       // Bytes 4-5: Target Setpoint Ticks / 8
                            pwm_scaled_16                               // Bytes 6-7: Servo PWM / 4
                        };
                        tx_state <= 4'd1;
                    end
                end

                4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6, 4'd7, 4'd8: begin
                    if (!w_tx_active && !r_tx_dv) begin
                        r_tx_byte <= tx_packet[63:56];
                        r_tx_dv   <= 1'b1;
                        tx_packet <= {tx_packet[55:0], 8'h00};
                        tx_state  <= tx_state + 4'd1;
                    end
                end

                4'd9: begin
                    // Wait for final byte to finish before returning to idle
                    if (w_tx_done) begin
                        tx_state <= 4'd0;
                    end
                end

                default: tx_state <= 4'd0;
            endcase
        end
    end

    reg [31:0]count;
    reg [3:0] NextState;
    wire [3:0] State;
    reg RTrig;
    reg [31:0] RPeriod;
    wire [31:0] Period;

    assign State = NextState;
    assign Trig = RTrig;

   
// Echo timing is 58us / 10ns = 5800 Ticks = 1cm
    reg [31:0] MIN_DIST_TICKS = 32'd11600;   // Fallback: ~2cm in clock cycles (2 * 5800) (TICKS were measured  by another an extra 10)
    reg [31:0] MAX_BOUND_TICKS = 32'd330600; // Fallback: ~57cm in clock cycles (57 * 5800)
    localparam [31:0] SETPOINT_TICKS  = 32'd171100; // Fallback: ~29.5cm center point (Needs to not change as it is the main center point value)
    
     reg [31:0] Modified_TICKS = SETPOINT_TICKS;
    
    
    //Echo sync
    reg Echo_1, Echo_2;
    //Reading Checker: Max and MIN distance to be measure at 
    parameter [31:0] MIN =  32'd5800; //~0cm minimum range
    parameter [31:0] MAX = 32'd350000;// 60cm MAX range
    
    reg [7:0] Row_counter = 8'd10; // Amount of movement needed to set the ball midpoint
    reg center = 0; // ball Midpoint
    reg [7:0] Row = 0;

    // ---------------------------------------------------------------
    // Issue #5: ball sometimes stops off-center
    // Near the center the P term is too small to beat the ball's static
    // friction, so the ball can sit still a few cm away and nothing moves it.
    // 1) Better readings: median of the last 3 valid pings, so one bad echo
    //    can't jerk the beam or spike the D term.
    // 2) Bump: if the ball stays still outside CENTER_BAND for ~0.5 s, tilt the
    //    beam firmly toward the center for ~120 ms to break it loose, then let
    //    the PID take over again. sw[13] up turns the bump off.
    // ---------------------------------------------------------------
    localparam [32:0] CENTER_BAND   = 33'd8_700;  // 1.5 cm: close enough, no bump
    localparam [31:0] STILL_TICKS   = 32'd580;    // moved < 1 mm in one sample = stuck. A stuck ball reads
                                                  // the exact same value every ping; 0.3 cm also caught a
                                                  // ball slowing down to turn around and kicked it mid swing.
    localparam [4:0]  STALL_SAMPLES = 5'd8;       // 8 x 60 ms = ~0.5 s stuck before a bump
    localparam [2:0]  KICK_SAMPLES  = 3'd3;       // bump lasts 3 x 60 ms (~180 ms)
    localparam [63:0] KICK_PWM      = 64'd20_000; // bump tilt from level: 130k or 170k. The bump skips the
                                                  // 140k-160k PID clamp (8k inside it was too weak to move
                                                  // the ball). Calibration already uses 120k-180k.

    reg [31:0] ping_hist0 = 0, ping_hist1 = 0, ping_hist2 = 0; // last 3 valid readings
    reg [31:0] ball_pos    = 0;  // filtered position
    reg [31:0] last_pos    = 0;
    reg [31:0] pos_delta   = 0;  // how far the ball moved since the last sample
    reg [4:0]  stall_count = 0;
    reg [2:0]  kick_count  = 0;
    reg        kick_up     = 0;  // 1 = higher PWM (ball rolls away from the sensor)

    function [31:0] median3;
        input [31:0] a, b, c;
        median3 = (a > b) ? ((b > c) ? b : ((a > c) ? c : a))
                          : ((a > c) ? a : ((b > c) ? c : b));
    endfunction
    
    

    reg [31:0] calib_timer = 0;
    reg [3:0]  boot_state = 0;
    reg [63:0] calib_pwm_output = 64'd150_000; // Center
    reg        calibration_done = 0;

    reg [63:0] pid_pwm_input = 64'd150_000;

    wire [31:0] Kp_scaled = 32'd030; // Equivalent to Kp = 0.25 (scaled by 256)
    wire [31:0] Ki_scaled = 32'd004;
    wire [31:0] Kd_scaled = 32'd090; // incremented kd to not let ball overshoot (Still updating values, temporary fix) 
    
    reg signed [32:0] error;
    reg signed [64:0] p_term;

    reg signed [39:0] i_accumulator;
    reg signed [32:0] i_term;

    reg signed [64:0] d_term;
    reg signed [32:0] last_error;
    reg signed [32:0] error_diff;
    reg signed [32:0] total_err; //Error value being stored
    

    reg signed [64:0] target_pwm;
    
    // Reset Button Setup(BTNC)
    reg button = 0;
    reg button_2 = 0;
    reg Clear = 0;
    reg Prev = 0;
    reg [19:0] debounce = 0;

  // High and Low changing increments
     wire [31:0] Low = MIN_DIST_TICKS  + 32'd5800;
     wire [31:0] High = MAX_BOUND_TICKS - 32'd5800;
     
     //Have an error where ball was stuck when midpoint is changed, need to set recalibration
     
  //Switch 0 toggle
     wire toggle = sw[0];


     always @(posedge clk100) begin
     if (reset_pulse || !calibration_done || !toggle) begin
            // BTNC pressed or still calibrating: original center target
            Modified_TICKS <= SETPOINT_TICKS;
       
        end // Changes midpoint location by 1cm
        else if (btnr_press) begin
            if (Modified_TICKS + 32'd5800 <= High)
                    Modified_TICKS <= Modified_TICKS +32'd5800;
                end
        else if (btnl_press) begin
            if (Modified_TICKS >= Low + 32'd5800)
                Modified_TICKS <= Modified_TICKS - 32'd5800;
        end
    end

    always @(posedge clk100) begin
        button <= btnc;
        button_2 <= button;
        if (button_2 == Clear) debounce <= 0;
        else begin
            debounce <= debounce + 1;
            if (debounce == 20'd1_000_000) begin   // ~10 ms 
                Clear <= button_2;
                debounce <= 0;
            end
        end
        Prev <= Clear;
    end

    wire reset_pulse = Clear & ~Prev;
    
    
    ///---------Moving Ball Center
    wire btnr_press;
    wire btnl_press;
    button_pulse BR (clk100, btnr, btnr_press);
    button_pulse BL (clk100, btnl, btnl_press);

    initial begin
        NextState <= 4'h0;
        last_error <= 33'h0;
        i_accumulator <= 40'h0;
    end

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
        if (State == 4'h2 && ack_sync[1] == sample_request) begin
            sample_data <= {RPeriod, Modified_TICKS};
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
    
    always @(posedge clk100) begin
        count <= count + 1;
        
        //Synchronizer for flip-Flop Echo, 2 will recieve old data with every new change from echo
        Echo_2 <= Echo_1; 
        Echo_1 <= Echo;
        

         case (State)
        4'h0: begin                       // init trigger
            RTrig <= 1'b0;
            count <= 32'h0;
            NextState <= 4'h1;
        end

        4'h1: begin                       // trigger + measure echo
            if (count < 32'd1_000) begin
                RTrig <= 1'b1;
                RPeriod <= 32'h0;
            end
            else if (count < 32'd6_000_000) begin
                RTrig <= 1'b0;
                if (Echo_2 == 1) RPeriod <= RPeriod + 32'd1;
            end
            else NextState <= 4'h2;
        end

        4'h2:                       // calibration, then hand off to control
            if (!calibration_done) begin
                calib_timer <= calib_timer + 32'd6_000_000;
                case (boot_state)
                    4'd0: begin
                        calib_pwm_output <= 64'd120_000;           // tilt toward sensor
                        if (calib_timer >= 32'd400_000_000) begin
                            calib_timer <= 0; boot_state <= 4'd1;
                        end
                    end
                    4'd1: begin
                        if (RPeriod > MIN) MIN_DIST_TICKS <= RPeriod + 32'd5800;
                        calib_timer <= 0; boot_state <= 4'd2;
                    end
                    4'd2: begin
                        calib_pwm_output <= 64'd180_000;           // tilt away from sensor
                        if (calib_timer >= 32'd400_000_000) begin
                            calib_timer <= 0; boot_state <= 4'd3;
                        end
                    end
                    4'd3: begin
                        if (RPeriod > MIN) MAX_BOUND_TICKS <= RPeriod - 32'd5800;
                        calib_timer <= 0; boot_state <= 4'd4;
                    end
                    4'd4: begin
                        calib_pwm_output <= 64'd150_000;           // level
                        calib_timer <= 0; boot_state <= 4'd5;
                    end
                    4'd5: begin
                        if (calib_timer >= 32'd100_000_000) calibration_done <= 1'b1;
                    end
                endcase
                NextState <= 4'h0;
            end
            else NextState <= 4'h3;
      
        // ---- Extra cases to keep the ball to be measuring----
        4'h3: begin                       // error = setpoint - filtered position
            if (RPeriod > MIN && RPeriod < MAX) begin
                ball_pos  = median3(ping_hist0, ping_hist1, ping_hist2);
                error     <= $signed({1'b0, Modified_TICKS}) - $signed({1'b0, ball_pos});
                pos_delta <= (ball_pos > last_pos) ? (ball_pos - last_pos) : (last_pos - ball_pos);
                last_pos  <= ball_pos;
                NextState <= 4'h4;
            end
            else NextState <= 4'h0;       // Error:re-measure entirely
        end

        4'h4: begin
            p_term     <= (error * $signed({1'b0, Kp_scaled})) >>> 8;
            error_diff <= error - last_error;
            total_err    <= error[32] ? -error : error;  //Will store the value if the 32bit is 1 or 0
            NextState  <= 4'h5;
        end

        4'h5: begin
            d_term    <= (error_diff * $signed({1'b0, Kd_scaled})) >>> 8;

            // Stuck-ball detection for the bump
            if (kick_count != 0) begin
                kick_count  <= kick_count - 3'd1;
                stall_count <= 5'd0;
            end
            else if (!sw[13] && total_err > $signed(CENTER_BAND) && pos_delta < STILL_TICKS) begin
                if (stall_count >= STALL_SAMPLES - 5'd1) begin
                    stall_count <= 5'd0;
                    kick_count  <= KICK_SAMPLES;
                    kick_up     <= ~error[32];   // ball too close to sensor -> roll it away
                end
                else stall_count <= stall_count + 5'd1;
            end
            else stall_count <= 5'd0;

            NextState <= 4'h6;
        end

        4'h6: begin
            if (kick_count != 0)              // bump: firm tilt toward the center
                target_pwm <= kick_up ? $signed({1'b0, 64'd150_000 + KICK_PWM})
                                      : $signed({1'b0, 64'd150_000 - KICK_PWM});
            else
                target_pwm <= $signed(65'd150_000) + p_term + d_term;
            NextState  <= 4'h7;
        end

        4'h7: begin                       // clamp, remember error, check center(updated clamp)
            if (kick_count != 0)                        pid_pwm_input <= target_pwm[63:0]; // bump: own range
            else if (target_pwm > $signed(65'd160_000)) pid_pwm_input <= 64'd160_000;
            else if (target_pwm < $signed(65'd140_000)) pid_pwm_input <= 64'd140_000;
            else                                        pid_pwm_input <= target_pwm[63:0];

            last_error <= error;

            if (total_err < $signed({1'b0, 32'd5800})) begin
                if (Row < Row_counter) Row <= Row + 1;
            end
            else Row <= 0;
            center <= (Row >= Row_counter);

            NextState <= 4'h0;            // measure again
        end

        default: NextState <= 4'h0;
        endcase

        // Keep the last 3 valid readings for the median filter (also during
        // calibration, so the filter is already full when control starts)
        if (State == 4'h2 && RPeriod > MIN && RPeriod < MAX) begin
            ping_hist2 <= ping_hist1;
            ping_hist1 <= ping_hist0;
            ping_hist0 <= RPeriod;
        end
        //Resets entire ball location along with the changed values
        if (reset_pulse) begin
            NextState        <= 4'h0;
            count            <= 32'h0;
            RTrig            <= 1'b0;
            RPeriod          <= 32'h0;

            calibration_done <= 1'b0;
            boot_state       <= 4'd0;
            calib_timer      <= 32'd0;
            calib_pwm_output <= 64'd150_000;
            MIN_DIST_TICKS   <= 32'd11600;
            MAX_BOUND_TICKS  <= 32'd330600;

            pid_pwm_input    <= 64'd150_000;
            last_error       <= 33'sd0;
            i_accumulator    <= 40'sd0;
            error            <= 33'sd0;
            Row              <= 8'd0;
            center           <= 1'b0;

            ping_hist0       <= 32'd0;
            ping_hist1       <= 32'd0;
            ping_hist2       <= 32'd0;
            last_pos         <= 32'd0;
            pos_delta        <= 32'd0;
            stall_count      <= 5'd0;
            kick_count       <= 3'd0;
        end
         
        
    end

wire [63:0] active_internal_drive = (!calibration_done) ? calib_pwm_output : pid_pwm_input;
wire [63:0] multiplexed_pwm_input = (sw[15] == 1'b1) ? 64'd120_000 : active_internal_drive;






//              Angle-Degree Converter
// Real value = 1180 * (beam degrees / servo degrees). Display show 54.1 at beginning, so calculated the differece between the values, may be incorrect or need to fix.
    localparam signed [15:0] Angle_Calibration = 16'sd982;

    //Position: latch only complete, valid echo reading
    reg [31:0] distance_ticks = 32'd0;
    always @(posedge clk100)
        if (State == 4'h2 && RPeriod > MIN && RPeriod < MAX)
            distance_ticks <= RPeriod;

    //  mm = ticks/580 ~ (ticks*7232) Shifts >>22
    wire [31:0] tick_mm = distance_ticks[18:0] * 13'd7232;
    reg  [13:0] dist_mm = 14'd0; //ball distance in milimeters
    always @(posedge clk100)
        dist_mm <= tick_mm >> 22;

    // Angle: derived from the PWM (after PWM clamp)
    wire [31:0] drive   = multiplexed_pwm_input[31:0];
    wire [31:0] drive_c = (drive < 32'd100_000) ? 32'd100_000 :
                          (drive > 32'd200_000) ? 32'd200_000 : drive;

    wire signed [18:0] angle_diff = $signed({1'b0, drive_c[17:0]}) - 19'sd150_000;

    reg signed [34:0] angle = 35'sd0;      // signed degit to tenths of the degree
    reg        [13:0] angle_magnitude = 14'd0;
    reg               angle_signed = 1'b0;
    always @(posedge clk100) begin
        angle   <= (angle_diff * Angle_Calibration) >>> 16;
        angle_signed <= angle[34];
        angle_magnitude <= angle[34] ? -angle[13:0] : angle[13:0];
    end

    reg [15:0] pos_bcd = 16'd0;
    reg [15:0] angle_bcd = 16'd0;
    always @(posedge clk100) begin
        pos_bcd   <= bin2bcd14(dist_mm);
        angle_bcd <= bin2bcd14(angle_magnitude);
    end

    // Left 4 digits: sign, tens, ones, tenths -> -12.5
    // Right 4 digits: mm shown as cm with one decimal -> 29.5 cm
    // sign nib: E = '-', F = blank
    wire [3:0]  signed_digit = angle_signed ? 4'hE : 4'hF;
    wire [31:0] display_num = {signed_digit, angle_bcd[11:0], pos_bcd};









    PWM_Gen IN105 (clk100, multiplexed_pwm_input, PWM);

//DP_MASK adds the decimal point for degrees
    // Left 4 digits show angle, Right 4 shows position 
    SSEG #(.DP_MASK(8'b0010_0010)) IN106 (seg,disp,clk100,display_num);
        

endmodule





module PWM_Gen(clk100, Input, PWM_Pulse);
    input clk100;
    input [63:0] Input;
    output reg PWM_Pulse;
    
    reg [63:0] Count;
//    reg [63:0] RInput;
    wire [63:0] RInput;
    initial begin
        Count = 0;
        PWM_Pulse = 0;
    end
    
    always@(posedge clk100) begin
        Count <= Count + 64'd1;
        if(Count == 64'd600_000) Count <= 64'd0000000;  //6ms period
    end

    //Limits PWM output to a range: 1ms-2ms 
    assign RInput = (Input < 64'd100_000)? 64'd100_000:((Input > 64'd200_000)? 64'd200_000:Input);  
               
    always@(*) begin
        if(RInput > Count) PWM_Pulse = 1;
        else PWM_Pulse = 0;
    end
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





// Button Press: Sends signal to clk when its pressed
module button_pulse(clk100, button, pulse);
    input clk100, button;
    output pulse;
    reg seq_1 = 0, seq_2 = 0, clean = 0, prev = 0;
    reg [19:0] count = 0;

    always @(posedge clk100) begin
        seq_1 <= button;
        seq_2 <= seq_1;
        if (seq_2 == clean) count <= 0;
        else begin
            count <= count + 1;
            if (count == 20'd1_000_000) begin   // ~10 ms stable
                clean <= seq_2;
                count <= 0;
            end
        end
        prev <= clean;
    end

    assign pulse = clean & ~prev;
endmodule
