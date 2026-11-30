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

    // Test commands over the USB serial port (9600 baud, one ASCII byte each),
    // so a laptop script can run tuning tests without anyone flipping switches.
    // Nothing changes unless a command is received.
    //   r / l   move the target 1 cm away from / toward the sensor (like BTNR/BTNL)
    //   c       target back to center, buttons/sw[0] in charge again
    //   b / n   breakaway I mode on / back to sw[7]
    //   0 to 3  Kd select (like sw[9:8]),  k  back to sw[9:8]
    //   4 to 7  Ki select (like sw[12:11]), j  back to sw[12:11]
    reg       u_tgt = 0, u_brk = 0, u_kd_en = 0, u_ki_en = 0;
    reg [1:0] u_kd = 0, u_ki = 0;
    reg       rx_r = 0, rx_l = 0, rx_c = 0;
    always @(posedge clk100) begin
        rx_r <= 1'b0; rx_l <= 1'b0; rx_c <= 1'b0;
        if (w_rx_dv) begin
            case (w_rx_byte)
                "r": begin rx_r <= 1'b1; u_tgt <= 1'b1; end
                "l": begin rx_l <= 1'b1; u_tgt <= 1'b1; end
                "c": begin rx_c <= 1'b1; u_tgt <= 1'b0; end
                "b": u_brk <= 1'b1;
                "n": u_brk <= 1'b0;
                "0", "1", "2", "3": begin u_kd <= w_rx_byte[1:0]; u_kd_en <= 1'b1; end
                "k": u_kd_en <= 1'b0;
                "4", "5", "6", "7": begin u_ki <= w_rx_byte[1:0]; u_ki_en <= 1'b1; end
                "j": u_ki_en <= 1'b0;
                default: ;
            endcase
        end
    end
    wire [1:0] kd_sel = u_kd_en ? u_kd : sw[9:8];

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
                            {boot_state, calibration_done,              // Byte 1: Status Flags
                             (kick_count != 0), i_enable, i_adding},    //   low bits: bump, I on, I adding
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
    // Kd picked with sw[9:8] so it can be tuned without a rebuild:
    // 00 = 90 (old value), 01 = 110, 10 = 130, 11 = 150 (all /256)
    wire [31:0] Kd_scaled = (kd_sel == 2'd0) ? 32'd090 :
                            (kd_sel == 2'd1) ? 32'd110 :
                            (kd_sel == 2'd2) ? 32'd130 : 32'd150;

    reg signed [32:0] error;
    reg signed [64:0] p_term;

    // ---------------------------------------------------------------
    // Issue #4: Integral term, with anti-windup
    // The old I term added the error every sample and could store up to
    // +-3125 PWM, so it kept pushing after the ball passed the center and
    // the ball swung side to side. This version only lets the I term learn
    // a small, slow correction (servo not level, friction near the center):
    //   * sw[14] up turns the I term on. Down = same PD as before.
    //   * It only adds up while the ball is within I_BAND of the setpoint
    //     AND moving slowly. While the ball is swinging through the center
    //     it is held, which is what stops the overshoot.
    //   * Held while the stuck-ball bump is active, and while the output is
    //     pinned at the PID clamp in the same direction (no windup).
    //   * Held (not added to) inside I_DEAD, about one sensor step. The sensor
    //     can't tell positions closer than that apart, and adding up its noise
    //     there made the beam slowly rock back and forth.
    //   * Cleared when the ball is farther than I_CLEAR_BAND, when sw[14]
    //     goes down, and on BTNC.
    //   * Capped so the I term can never be more than I_MAX_PWM.
    // i_term = i_accumulator * Ki / 4096   (one add per ~60 ms sample)
    // Tuning: sw[12:11] picks Ki = KI_BASE x1, x2, x4, x8 without a rebuild.
    //   With KI_BASE = 8, a steady 1 cm error grows the I term by ~11 PWM per
    //   sample (~190 PWM/s) at x1. The cap shrinks as Ki grows so the max
    //   I term stays I_MAX_PWM.
    // LEDs: 0 = I on, 1 = adding up, 2 = held, 3 = at the cap, 4 = bump,
    //       7 = ball centered.
    // ---------------------------------------------------------------
    localparam [7:0]         KI_BASE      = 8'd8;        // Ki = 8/4096 at sw[12:11] = 00
    localparam integer       I_SHIFT      = 12;          // Ki scale (4096)
    localparam integer       I_MAX_PWM    = 2_000;       // most the I term can add (PWM ticks)
    localparam signed [39:0] I_ACC_BASE   = (I_MAX_PWM << I_SHIFT) / KI_BASE; // cap at x1
    localparam signed [32:0] I_BAND       = 33'sd17_400; // 3 cm: only learn this close to the setpoint
    localparam signed [32:0] I_DEAD       = 33'sd3_500;  // 0.6 cm: close enough, hold
    localparam signed [32:0] I_CLEAR_BAND = 33'sd34_800; // 6 cm: farther than this, start over
    localparam [31:0]        I_MOVE_TICKS = 32'd2_900;   // moved > 0.5 cm in one sample = moving, hold

    // Breakaway mode (sw[7] up). Logged: the ball sat 1 cm off for 2+ minutes
    // with the I term pinned at its 2000 cap, so friction needs more than that
    // to break. In this mode the cap is I_MAX_BRK, and the stored push drains
    // the moment it has done its job: halved every sample the ball rolls faster
    // than I_MOVE_TICKS, and cleared when the ball crosses the setpoint. So it
    // can push hard to unstick the ball without carrying that push past center.
    localparam integer       I_MAX_BRK    = 6_000;
    localparam signed [39:0] I_ACC_BRK    = (I_MAX_BRK << I_SHIFT) / KI_BASE;
    wire i_brk = sw[7] | u_brk;

    wire        i_enable  = sw[14];
    wire [1:0]  ki_sel    = u_ki_en ? u_ki : sw[12:11];
    wire [7:0]  Ki_scaled = KI_BASE << ki_sel;
    wire signed [39:0] i_acc_lim = (i_brk ? I_ACC_BRK : I_ACC_BASE) >>> ki_sel;

    reg signed [39:0] i_accumulator;
    reg signed [32:0] i_term = 0;
    reg i_adding = 0, i_holding = 0, i_capped = 0;

    // |error| and the next accumulator value, clamped to +-i_acc_lim
    wire signed [32:0] abs_error = error[32] ? -error : error;
    wire signed [40:0] i_acc_sum = i_accumulator + error;
    wire signed [40:0] i_acc_next = (i_acc_sum >  i_acc_lim) ?  i_acc_lim :
                                    (i_acc_sum < -i_acc_lim) ? -i_acc_lim : i_acc_sum;
    wire signed [39:0] i_acc_held = (i_accumulator >  i_acc_lim) ?  i_acc_lim :
                                    (i_accumulator < -i_acc_lim) ? -i_acc_lim : i_accumulator;
    wire signed [47:0] i_product  = i_accumulator * $signed({1'b0, Ki_scaled});

    reg signed [64:0] d_term;
    reg signed [32:0] last_error;
    reg signed [32:0] error_diff;
    reg signed [32:0] total_err; //Error value being stored
    

    reg signed [64:0] target_pwm = 65'sd150_000;

    // Beam level trim. Logged on the real beam: around 150k, a ball pushed from
    // the sensor end swung 11 to 16 cm past center but only 4 to 8 cm from the far
    // end. Around 148.5k it flipped: 11 to 14 cm from the far end, ~4 cm from the
    // sensor end. So the beam's true level sits between the two, and the PID works
    // around LEVEL_PWM (the clamp stays +-PWM_SPAN around it). Calibration still
    // uses 150k. If one side swings much more than the other, nudge this.
    localparam [63:0] LEVEL_PWM = 64'd149_250;
    localparam [63:0] PWM_SPAN  = 64'd10_000;
    localparam signed [64:0] PWM_HI = $signed({1'b0, LEVEL_PWM + PWM_SPAN});
    localparam signed [64:0] PWM_LO = $signed({1'b0, LEVEL_PWM - PWM_SPAN});

    // ---------------------------------------------------------------
    // Servo jitter fix: with the bump off the beam buzzed up and down a little.
    // The sensor reading wobbles by a few mm, and Kd turns each 1 mm wobble
    // into ~2 us of servo pulse, which is enough to make the servo twitch.
    //   * D term uses the average of the last two error changes, and changes
    //     smaller than D_NOISE count as zero.
    //   * Output deadband: the servo command only moves when the new value
    //     differs from the current one by OUT_DEADBAND or more.
    //   * sw[10] up turns both off (old behavior) so you can compare.
    // ---------------------------------------------------------------
    localparam signed [33:0] D_NOISE      = 34'sd1_160;  // 2 mm change per sample = noise
    localparam [17:0]        OUT_DEADBAND = 18'd250;     // 2.5 us of servo pulse
    wire smooth_on = ~sw[10];

    // Sensor noise near rest: logged on the real beam, a ball sitting still reads
    // up to 3 different values ~1.3 cm apart (e.g. 175.0k, 179.6k, 182.6k ticks),
    // in random order. Median of 3 can't hide that, and every jump moved the servo
    // ~14 us (that was the buzzing). So the controller uses a smoothed position:
    // each sample moves it 1/4 of the way to the new median (this averages the
    // noise out while the ball sits still). If the reading is more than POS_JUMP
    // away, the ball is really moving, so it jumps straight to the new value and
    // adds no lag. Tested offline on the logged data: ~5x fewer servo changes at
    // rest and no added delay during a fast roll. sw[10] up turns this off too.
    localparam [31:0] POS_JUMP    = 32'd8_700; // 1.5 cm: real move, take it now
    reg  [31:0] pos_used = 0;   // position the controller uses
    reg  [31:0] pos_jump_r = 0;
    reg         pos_up     = 0;
    wire [31:0] pos_jump = (ball_pos > pos_used) ? (ball_pos - pos_used) : (pos_used - ball_pos);

    reg signed [32:0] prev_diff = 0;   // last sample's error change
    reg signed [32:0] d_in      = 0;   // what the D term uses
    reg        [63:0] pwm_next  = 64'd150_000; // clamped command before the deadband
    wire signed [33:0] diff_avg = ($signed({error_diff[32], error_diff}) + $signed({prev_diff[32], prev_diff})) >>> 1;
    // Commands are always 120k-180k, so 18 bits is enough (keeps this short for timing)
    wire        [17:0] pwm_step = (pwm_next[17:0] > pid_pwm_input[17:0]) ? (pwm_next[17:0] - pid_pwm_input[17:0])
                                                                       : (pid_pwm_input[17:0] - pwm_next[17:0]);
    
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
     if (reset_pulse || !calibration_done || rx_c || !(toggle || u_tgt)) begin
            // BTNC pressed or still calibrating: original center target
            Modified_TICKS <= SETPOINT_TICKS;
       
        end // Changes midpoint location by 1cm
        else if (btnr_press || rx_r) begin
            if (Modified_TICKS + 32'd5800 <= High)
                    Modified_TICKS <= Modified_TICKS +32'd5800;
                end
        else if (btnl_press || rx_l) begin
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
                ball_pos  <= median3(ping_hist0, ping_hist1, ping_hist2);
                NextState <= 4'hA;
            end
            else NextState <= 4'h0;       // Error:re-measure entirely
        end

        4'hA: begin                       // step filter (see "Sensor step flicker" above)
            pos_jump_r <= pos_jump;       // registered so timing passes
            pos_up     <= (ball_pos > pos_used);
            NextState  <= 4'hC;
        end

        4'hC: begin
            if (!smooth_on || pos_jump_r > POS_JUMP)
                pos_used <= ball_pos;
            else if (pos_up)
                pos_used <= pos_used + (pos_jump_r >> 2);
            else
                pos_used <= pos_used - (pos_jump_r >> 2);
            NextState <= 4'hB;
        end

        4'hB: begin
            error     <= $signed({1'b0, Modified_TICKS}) - $signed({1'b0, pos_used});
            pos_delta <= (pos_used > last_pos) ? (pos_used - last_pos) : (last_pos - pos_used);
            last_pos  <= pos_used;
            NextState <= 4'h4;
        end

        4'h4: begin
            p_term     <= (error * $signed({1'b0, Kp_scaled})) >>> 8;
            error_diff <= error - last_error;
            total_err    <= error[32] ? -error : error;  //Will store the value if the 32bit is 1 or 0

            // Integral (issue #4). target_pwm still holds last sample's output here.
            i_adding  <= 1'b0;
            i_holding <= 1'b0;
            if (!i_enable || abs_error > I_CLEAR_BAND
                || (i_brk && error[32] != last_error[32])) begin
                i_accumulator <= 40'sd0;                       // off, far away, or (breakaway) crossed
            end
            else if (i_brk && pos_delta > I_MOVE_TICKS) begin
                i_accumulator <= i_accumulator >>> 1;          // breakaway: it's rolling, drain fast
                i_holding     <= 1'b1;
            end
            else if (kick_count != 0                               // bump is driving the beam
                     || abs_error > I_BAND                         // not close enough yet
                     || pos_delta > I_MOVE_TICKS                   // ball still rolling
                     || abs_error < I_DEAD                         // close enough: hold, don't hunt
                     || (target_pwm > PWM_HI && !error[32])        // pinned high, wants higher
                     || (target_pwm < PWM_LO &&  error[32])) begin // pinned low, wants lower
                i_accumulator <= i_acc_held;                   // hold (re-cap if Ki was raised)
                i_holding     <= 1'b1;
            end
            else begin
                i_accumulator <= i_acc_next[39:0];
                i_adding      <= 1'b1;
            end
            NextState  <= 4'h5;
        end

        4'h5: begin
            if (!smooth_on)
                d_in <= error_diff;
            else if (diff_avg < D_NOISE && diff_avg > -D_NOISE)
                d_in <= 33'sd0;
            else
                d_in <= diff_avg[32:0];
            prev_diff <= error_diff;
            i_term    <= i_product >>> I_SHIFT;
            i_capped  <= (i_accumulator >= i_acc_lim) || (i_accumulator <= -i_acc_lim);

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
            d_term    <= (d_in * $signed({1'b0, Kd_scaled})) >>> 8;
            NextState <= 4'h7;
        end

        4'h7: begin
            if (kick_count != 0)              // bump: firm tilt toward the center
                target_pwm <= kick_up ? $signed({1'b0, LEVEL_PWM + KICK_PWM})
                                      : $signed({1'b0, LEVEL_PWM - KICK_PWM});
            else
                target_pwm <= $signed({1'b0, LEVEL_PWM}) + p_term + i_term + d_term;
            NextState  <= 4'h8;
        end

        4'h8: begin                       // clamp (updated clamp)
            if (kick_count != 0)                        pwm_next <= target_pwm[63:0]; // bump: own range
            else if (target_pwm > PWM_HI)               pwm_next <= LEVEL_PWM + PWM_SPAN;
            else if (target_pwm < PWM_LO)               pwm_next <= LEVEL_PWM - PWM_SPAN;
            else                                        pwm_next <= target_pwm[63:0];
            NextState <= 4'h9;
        end

        4'h9: begin                       // output deadband, remember error, check center
            if (kick_count != 0 || !smooth_on || pwm_step >= OUT_DEADBAND)
                pid_pwm_input <= pwm_next;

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
            pwm_next         <= 64'd150_000;
            prev_diff        <= 33'sd0;
            d_in             <= 33'sd0;
            last_error       <= 33'sd0;
            i_accumulator    <= 40'sd0;
            i_term           <= 33'sd0;
            i_adding         <= 1'b0;
            i_holding        <= 1'b0;
            i_capped         <= 1'b0;
            target_pwm       <= 65'sd150_000;
            error            <= 33'sd0;
            Row              <= 8'd0;
            center           <= 1'b0;

            ping_hist0       <= 32'd0;
            ping_hist1       <= 32'd0;
            ping_hist2       <= 32'd0;
            last_pos         <= 32'd0;
            ball_pos         <= 32'd0;
            pos_used         <= 32'd0;
            pos_delta        <= 32'd0;
            stall_count      <= 5'd0;
            kick_count       <= 3'd0;
        end
         
        
    end

// Status LEDs for testing the I term (see the issue #4 notes above)
always @(posedge clk100)
    LED <= {center, 2'b00, (kick_count != 0), i_capped & i_enable, i_holding, i_adding, i_enable};

wire [63:0] active_internal_drive =(!calibration_done) ? calib_pwm_output : pid_pwm_input;
// Manual mode (sw[15] up): sw[6:1] set the servo directly over the full 1 ms to
// 2 ms range, 100,000 + sw[6:1] * 1587 (all down = 1.0 ms, all up = ~2.0 ms).
// The display shows the raw ping echo count in hex while in this mode.
wire [63:0] manual_pwm = 64'd100_000 + sw[6:1] * 64'd1587;
wire [63:0] multiplexed_pwm_input = (sw[15] == 1'b1) ? manual_pwm : active_internal_drive;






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

    // Registered so the PWM mux and clamp don't sit in front of the multiplier
    // in one clock (this path missed 100 MHz timing by 0.08 ns otherwise)
    reg signed [18:0] angle_diff = 19'sd0;
    always @(posedge clk100)
        angle_diff <= $signed({1'b0, drive_c[17:0]}) - 19'sd150_000;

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
    // sw[15] up: show the echo count (10 ns ticks of the last valid ping) in hex
    wire [31:0] display_sel = sw[15] ? distance_ticks : display_num;
    SSEG #(.DP_MASK(8'b0010_0010)) IN106 (seg,disp,clk100,display_sel,sw[15]);
        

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

module SSEG (seg,disp,clk100,BCD,HEX);
    input wire clk100;
    input wire [31:0] BCD;
    input wire HEX;        // 1 = show all 8 digits as hex (A-F), no decimal points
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
            4'hA: seg[6:0] = HEX ? 7'b0001000 : 7'b1111111;
            4'hB: seg[6:0] = HEX ? 7'b0000011 : 7'b1111111;
            4'hC: seg[6:0] = HEX ? 7'b1000110 : 7'b1111111;
            4'hD: seg[6:0] = HEX ? 7'b0100001 : 7'b1111111;
            4'hE: seg[6:0] = HEX ? 7'b0000110 : 7'b0111111;    // 'E' in hex, '-' otherwise
            default: seg[6:0] = HEX ? 7'b0001110 : 7'b1111111; // 'F' in hex, blank otherwise
        endcase
        end

always @(posedge Clk_Multi) begin
        Location <= Location + 1;
        disp   <= ~(8'b1 << Location[2:0]);
        Digit  <= BCD[{Location[2:0],2'b00} +: 4];
        seg[7] <= HEX | ~DP_MASK[Location[2:0]];   // active-low DP, off in hex mode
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
