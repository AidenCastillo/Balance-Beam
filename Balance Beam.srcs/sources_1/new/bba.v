`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: UTSA
// Engineer: Morton
// 
// Create Date: 11/08/2024 02:33:37 PM

//////////////////////////////////////////////////////////////////////////////////


module BBa(clk100,sw,seg,disp,PWM,Trig,Echo, UART_TXD, UART_TXD_IN, LED, CPU_RESETN, VGA_R, VGA_G, VGA_B, VGA_HS, VGA_VS);
    input clk100;
    input [15:0] sw;
    output  [7:0] seg;
    output  [7:0] disp;
    output PWM;
    output Trig;
    input Echo;
    input UART_TXD_IN;
    output UART_TXD;
    output reg [7:0] LED;
    input CPU_RESETN;
    output [3:0] VGA_R, VGA_G, VGA_B;
    output VGA_HS, VGA_VS;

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
                            RPeriod[15:0],                              // Bytes 2-3: Actual Ball Ticks
                            SETPOINT_TICKS[15:0],                       // Bytes 4-5: Target Setpoint Ticks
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


    reg [31:0] MIN_DIST_TICKS = 32'd1160;   // Fallback: ~2cm in clock cycles (2 * 580)
    reg [31:0] MAX_BOUND_TICKS = 32'd33060; // Fallback: ~57cm in clock cycles (57 * 580)
    reg [31:0] SETPOINT_TICKS  = 32'd17110; // Fallback: ~29.5cm center point

    reg [31:0] calib_timer = 0;
    reg [3:0]  boot_state = 0;
    reg [63:0] calib_pwm_output = 64'd150_000; // Center
    reg        calibration_done = 0;

    reg [63:0] pid_pwm_input = 64'd150_000;

    wire [31:0] Kp_scaled = 32'd032; // Equivalent to Kp = 0.25 (scaled by 256)
    wire [31:0] Ki_scaled = 32'd004;
    wire [31:0] Kd_scaled = 32'd032;
    
    reg signed [32:0] error;
    reg signed [64:0] p_term;

    reg signed [39:0] i_accumulator;
    reg signed [32:0] i_term;

    reg signed [64:0] d_term;
    reg signed [32:0] last_error;
    reg signed [32:0] error_diff;

    reg signed [64:0] target_pwm;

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
            sample_data <= {RPeriod, SETPOINT_TICKS};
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

        case (State)  
        4'h0:  begin  // Initialize trigger
            RTrig <= 1'b0;   //Use blocking here
            count <= 32'h00000000;  //Reset count 
            NextState <= 4'h1;  //Jump to the next state
        end
        
        4'h1:  begin
            if (count < 32'd1_000) begin
                RTrig <= 1'b1;
                RPeriod <= 32'h00000000;
            end
            else if ((count >= 32'd1_000) && (count < 32'd6_000_000)) begin 
                RTrig <= 1'b0;
                if(Echo == 1) RPeriod <= RPeriod + 32'd1;
            end
            else begin
                NextState <= 4'h2;
            end
        end
        
        4'h2:  begin // Start up calibration
            if (!calibration_done) begin
                calib_timer <= calib_timer + 32'd6_000_000;
                
                case(boot_state)
                    // Tilt beam down towards sensor (Ball rolls close)
                    4'd0: begin
                        calib_pwm_output <= 64'd120_000; 
                        if (calib_timer >= 32'd400_000_000) begin // 4 seconds finished settling
                            calib_timer <= 0;
                            boot_state  <= 4'd1;
                        end
                    end
                    
                    4'd1: begin
                        // Capture valid minimum measurement tick bounds
                        if (RPeriod > 32'd50) begin
                            MIN_DIST_TICKS <= RPeriod + 32'd580; // Add 1cm offset margin
                        end
                        calib_timer <= 0;
                        boot_state  <= 4'd2;
                    end
                    
                    // Tilt beam up away from sensor (Ball rolls to far end)
                    4'd2: begin
                        calib_pwm_output <= 64'd180_000; 
                        if (calib_timer >= 32'd400_000_000) begin // 4 seconds finished settling
                            calib_timer <= 0;
                            boot_state  <= 4'd3;
                        end
                    end
                    
                    4'd3: begin
                        // Capture valid maximum measurement tick bounds
                        if (RPeriod > 32'd50) begin
                            MAX_BOUND_TICKS <= RPeriod - 32'd580;
                        end
                        calib_timer <= 0;
                        boot_state  <= 4'd4;
                    end

                    // Mathematical Median Target Resolution
                    4'd4: begin
                        SETPOINT_TICKS   <= MIN_DIST_TICKS + ((MAX_BOUND_TICKS - MIN_DIST_TICKS) / 2);
                        calib_pwm_output <= 64'd150_000; // Level horizontal stance
                        calib_timer      <= 0;
                        boot_state       <= 4'd5;
                    end
                    
                    4'd5: begin
                        if (calib_timer >= 32'd100_000_000) begin // Wait 1 second to stabilize horizontal state
                            calibration_done <= 1'b1;
                        end
                    end
                endcase
            end else begin
                error <= $signed({1'b0, SETPOINT_TICKS}) - $signed({1'b0, RPeriod});

                p_term <= (error * $signed({1'b0, Kp_scaled})) >>> 8;

                i_accumulator <= i_accumulator + error;

                // Bound check incase of wind up effect
                if (i_accumulator > $signed(40'd200_000)) begin
                    i_accumulator <= $signed(40'd200_000);
                end else if (i_accumulator < $signed(-40'd200_000)) begin
                    i_accumulator <= $signed(-40'd200_000);
                end

                i_term <= (i_accumulator * $signed({1'b0, Ki_scaled})) >>> 8;

                // derivative = (error - lastError) / (elapsedTime / 1000.0);
                // Because dt is constant (6,000,000 clock cycles), division by dt is absorbed into Kd_scaled
                error_diff <= error - last_error;
                d_term <= (error_diff * $signed({1'b0, Kd_scaled})) >>> 8;

                // target_pwm <= $signed(65'd150_000) + p_term + i_term + d_term;
                // Deactivating i_term for now. It causes it to never balance, only loop between both sides
                target_pwm <= $signed(65'd150_000) + p_term + d_term;

                if (target_pwm > $signed(65'd190_000)) begin
                    pid_pwm_input <= 64'd190_000;
                end else if (target_pwm < $signed(65'd110_000)) begin
                    pid_pwm_input <= 64'd110_000;
                end else begin
                    pid_pwm_input <= target_pwm[63:0];
                end

                last_error <= error;
            end
            
            NextState <= 4'h0;
        end 
        
        default: NextState <= 4'h0;
        endcase
    end

    // Sw[15] manual override
    wire [63:0] active_internal_drive = (!calibration_done) ? calib_pwm_output : pid_pwm_input;
    wire [63:0] multiplexed_pwm_input = (sw[15] == 1'b1) ? 64'd120_000 : active_internal_drive;

    PWM_Gen IN105 (clk100, multiplexed_pwm_input, PWM);

    // Right 4 digits show live distance until the right side is saved
    SSEG IN106 (seg,disp,clk100,RPeriod);

endmodule
// ***********************************************************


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
        if(Count == 64'd600_000) Count <= 64'd0000000;  // ***Changed to 6ms period
    end

    //Limits PWM output to range of 1ms to 2ms = useful range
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

    reg [3:0] Location = 0;
    reg [3:0] Digit; // saves the BCD

    initial begin
        seg = 8'b00000000;
        disp = 8'b00000000;
        Location = 0;
        Digit = 0;
    end

    wire Clk_Multi; //clock
    CLK100MHZ_divider IN432476(clk100, Clk_Multi);

    always@(*) begin
        if(Digit == 4'b0000) seg[6:0] = 7'b1000000; // Make 0 with LEDs
        if(Digit == 4'b0001) seg[6:0] = 7'b1001111; // Make 1 with LEDs
        if(Digit == 4'b0010) seg[6:0] = 7'b0100100; // Make 2 with LEDs
        if(Digit == 4'b0011) seg[6:0] = 7'b0110000; // Make 3 with LEDs
        if(Digit == 4'b0100) seg[6:0] = 7'b0011001; // Make 4 with LEDs
        if(Digit == 4'b0101) seg[6:0] = 7'b0010010; // Make 5 with LEDs
        if(Digit == 4'b0110) seg[6:0] = 7'b0000010; // Make 6 with LEDs
        if(Digit == 4'b0111) seg[6:0] = 7'b1111000; // Make 7 with LEDs
        if(Digit == 4'b1000) seg[6:0] = 7'b0000000; // Make 8 with LEDs
        if(Digit == 4'b1001) seg[6:0] = 7'b0011000; // Make 9 with LEDs
        if(Digit == 4'b1010) seg[6:0] = 7'b0001000; // Make A with LEDs
        if(Digit == 4'b1011) seg[6:0] = 7'b0000011; // Make b with LEDs
        if(Digit == 4'b1100) seg[6:0] = 7'b1000110; // Make C with LEDs
        if(Digit == 4'b1101) seg[6:0] = 7'b0100001; // Make d with LEDs
        if(Digit == 4'b1110) seg[6:0] = 7'b0000110; // Make E with LEDs
        if(Digit == 4'b1111) seg[6:0] = 7'b0001110; // Make F with LEDs
    end

always@(posedge Clk_Multi) begin
    Location <= Location + 1;
    case(Location) // 7- Segment display
        0:  begin
                disp <= 8'b11111110;
                {seg[7],Digit} <= {1'b1,BCD[3:0]};
            end
        1:  begin
                disp <= 8'b11111101;
                {seg[7],Digit} <= {1'b1,BCD[7:4]};
            end
        2:  begin
                disp <= 8'b11111011;
                {seg[7],Digit} <= {1'b1,BCD[11:8]};
            end
        3:  begin
                disp <= 8'b11110111;
                {seg[7],Digit} <= {1'b1,BCD[15:12]};
            end
        4:  begin 
                disp <= 8'b11101111;
                {seg[7],Digit} <= {1'b1,BCD[19:16]}; 
            end
        5:  begin
                disp <= 8'b11011111;
                {seg[7],Digit} <= {1'b1,BCD[23:20]};
            end
        6:  begin
                disp <= 8'b10111111;
                {seg[7],Digit} <= {1'b1,BCD[27:24]};
            end
        7:  begin
                disp <= 8'b01111111;
                {seg[7],Digit} <= {1'b1,BCD[31:28]};
                Location <= 0;
            end
    endcase
end
endmodule


// ************************************************************************
module CLK100MHZ_divider(clk100, New_Clock);//New_Clock = 100M/10,000 = 10KHz
    input wire clk100;      // Input clock signal
    output reg New_Clock;         // Divided clock output
    
    reg [31:0] count = 32'b00000000; // [31:0] is large enough to hold any value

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
// ***********************************************************

