//`timescale 1ns / 1ps

//module main_system(
//    input clk,                          // 100 MHz physical crystal input on Nexys A7
//    output [1:0] LED,
//    output VGA_VS, output VGA_HS,
//    output [3:0] VGA_R, output [3:0] VGA_G, output [3:0] VGA_B
//);

//    wire clk_vga;
//    `ifdef VERILATOR
//        // In Verilator simulation, pass the high-speed input directly as your clock
//        assign clk_vga = clk;
//    `else
//        // In physical Vivado hardware, route the 100MHz pin through the Clock Wizard
//        clk_wiz_0 clk_gen_inst (
//            .clk_in1(clk),      // 100 MHz Input
//            .clk_out1(clk_vga)  // ~25.175 MHz Output Pixel Clock
//        );
//    `endif

//    parameter SLOW_COUNT = 25_000_000;
//    reg ext_we = 0;
//    reg [6:0] ext_c = 0;
//    reg [5:0] ext_r = 0;
//    reg [6:0] ext_d = 0;

//    // Pass the newly synthesized pixel clock (clk_vga) into your VGA top block
//    vga_top #(.SLOW_COUNT(SLOW_COUNT)) vga_inst (
//        .clk(clk_vga), .ext_write_en(ext_we), .ext_col(ext_c), .ext_row(ext_r), .ext_char(ext_d),
//        .LED(LED), .VGA_VS(VGA_VS), .VGA_HS(VGA_HS), .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B)
//    );

//    // Mock telemetry variables that shift over time to simulate a real hardware system
//    reg [7:0] servo_pos_ascii = 7'h30; // Starts at ASCII '0'
//    reg [31:0] simulate_timer = 0;

//    localparam [135:0] STR_LOCATION = "Current Location:"; // 17 characters * 8 = 136 bits
//    localparam [103:0] STR_SERVO    = "Moving servo:";    // 13 characters * 8 = 104 bits

//    // Sequential Tracking Registers
//    reg [3:0] state = 0;
//    reg [4:0] char_idx = 0;

//    // Run the layout engine synchronous to your pixel clock domain
//    always @(posedge clk_vga) begin
//        // --- Mock Hardware Telemetry Logic ---
//        simulate_timer <= simulate_timer + 1;
//        if (simulate_timer == SLOW_COUNT) begin
//            simulate_timer <= 0;
//            // Alternate character readouts between '0', '1', '2', '3'
//            servo_pos_ascii <= (servo_pos_ascii == 7'h33) ? 7'h30 : servo_pos_ascii + 1;
            
//            // Forcing a jump back to State 0 forces the display lines to overwrite old frames
//            state <= 4'd0; 
//        end

//        // --- Overwrite Graphics Layout Engine ---
//        case(state)
//            4'd0: begin
//                if (char_idx < 17) begin // 17 characters total
//                    ext_we   <= 1'b1;
//                    ext_r    <= 6'd2; 
//                    ext_c    <= 7'd0 + char_idx;
//                    ext_d    <= STR_LOCATION[135 - (char_idx * 8) -: 8];
//                    char_idx <= char_idx + 1;
//                end else begin
//                    // Append a space, then the dynamic variable right at Column 18
//                    ext_we   <= 1'b1;
//                    ext_r    <= 6'd2;
//                    ext_c    <= 7'd18; 
//                    ext_d    <= servo_pos_ascii; 
//                    char_idx <= 0;
//                    state    <= 4'd1;
//                end
//            end
//            4'd1: begin
//                ext_we <= 1'b0;
//                state  <= 4'd2;
//            end
//            4'd2: begin
//                if (char_idx < 13) begin // 13 characters total
//                    ext_we   <= 1'b1;
//                    ext_r    <= 6'd4; 
//                    ext_c    <= 7'd0 + char_idx;
//                    ext_d    <= STR_SERVO[103 - (char_idx * 8) -: 8];
//                    char_idx <= char_idx + 1;
//                end else begin
//                    // Append status 'U' or 'D' right at Column 14
//                    ext_we   <= 1'b1;
//                    ext_r    <= 6'd4;
//                    ext_c    <= 7'd14;
//                    ext_d    <= (servo_pos_ascii > 7'h31) ? 7'h55 : 7'h44; 
//                    char_idx <= 0;
//                    state    <= 4'd3;
//                end
//            end
//            4'd3: begin
//                ext_we <= 1'b0;
//                state  <= 4'd4;
//            end

//            4'd4: begin
//                ext_we <= 1'b0; // Standby
//            end
//            default: state <= 4'd4;
//        endcase
//    end
//endmodule




//module vga_top #(parameter SLOW_COUNT = 25_000_000)(
//    input clk,

//    input wire ext_write_en,       
//    input wire [6:0] ext_col,      
//    input wire [5:0] ext_row,      
//    input wire [6:0] ext_char,     

//    output [1:0]LED,
//    output VGA_VS, 
//    output VGA_HS, 
//    output [3:0]VGA_R, 
//    output [3:0]VGA_G, 
//    output [3:0]VGA_B
//    );

//	wire inDisplay, slow_clk;
//	wire [9:0]xpos ; 
//	wire [9:0]ypos ; 

//	vga_sync v1(clk, VGA_HS, VGA_VS, inDisplay, xpos, ypos); 

//    Clock_Gen #(.SLOW_COUNT(SLOW_COUNT)) slow_clk_gen(
//        .CLK(clk),
//        .EN(1'b1),
//        .tick(slow_clk)
//    );

//    // Compute RAM addresses right from the external row and col ports
//    wire [11:0] w_addr = (ext_row << 6) + (ext_row << 4) + ext_col;
//    wire [6:0]  current_char;
//    wire [7:0]  font_bits;

//    text_buffer tb (
//        .clk(clk),
//        .xpos(xpos),
//        .ypos(ypos),
//        .character(current_char),
//        .we(ext_write_en),
//        .write_addr(w_addr),
//        .din(ext_char)
//    );

//    font_rom fr (
//        .clk(clk),
//        .character(current_char),
//        .font_row(ypos[3:0]), 
//        .rom_data(font_bits)
//    );

//    reg [2:0] xpos_sub_delay1, xpos_sub_delay2;
//    reg       inDisplay_delay1, inDisplay_delay2;

//    always @(posedge clk) begin
//        xpos_sub_delay1  <= xpos[2:0];
//        inDisplay_delay1 <= inDisplay;
        
//        xpos_sub_delay2  <= xpos_sub_delay1;
//        inDisplay_delay2 <= inDisplay_delay1;
//    end

//    wire pixel_on = font_bits[3'd7 - xpos_sub_delay2];

//    reg [3:0] red_zone, green_zone, blue_zone;

//    always @(*) begin
//        if (inDisplay_delay2 && pixel_on) begin
//            red_zone   = 4'hF; 
//            green_zone = 4'hF;
//            blue_zone  = 4'hF;
//        end else begin
//            red_zone   = 4'h0; 
//            green_zone = 4'h0;
//            blue_zone  = 4'h0;
//        end
//    end

//    assign VGA_R = (inDisplay_delay2) ? red_zone : 4'h0;
//    assign VGA_G = (inDisplay_delay2) ? green_zone : 4'h0;
//    assign VGA_B = (inDisplay_delay2) ? blue_zone : 4'h0;

//    assign LED = 2'b00;
//endmodule



//module vga_sync(
//    input wire clk,
//    output hsync,
//    output vsync,
//    output inDisplay,
//    output reg [9:0] xCount /*verilator public_flat_rd*/,
//    output reg [9:0] yCount /*verilator public_flat_rd*/
//    );

//    parameter HDMAX = 640;           
//    parameter HFP   = 16;            
//    parameter HSP   = 96;            
//    parameter HBP   = 48;            
//    parameter HTOTAL = 800;          

//    parameter VDMAX = 480;           
//    parameter VFP   = 10;            
//    parameter VSP   = 2;             
//    parameter VBP   = 33;            
//    parameter VTOTAL = 525;          

//    initial begin
//        xCount = 0;
//        yCount = 0;
//    end

//    wire pixel_clk = clk;

//    always @ (posedge pixel_clk) begin
//        if (xCount == HTOTAL - 1) begin
//            xCount <= 0;
//            if (yCount == VTOTAL - 1) begin
//                yCount <= 0;
//            end else begin
//                yCount <= yCount + 1;
//            end
//        end else begin
//            xCount <= xCount + 1;
//        end
//    end

//    assign hsync = ~((xCount >= (HDMAX + HFP)) && (xCount < (HDMAX + HFP + HSP)));
//    assign vsync = ~((yCount >= (VDMAX + VFP)) && (yCount < (VDMAX + VFP + VSP)));
//    assign inDisplay = (xCount < HDMAX && yCount < VDMAX) ? 1'b1 : 1'b0;

//endmodule

//module Clock_Gen #(parameter SLOW_COUNT = 25_000_000) // (~1 sec at 25MHz VGA clock)
//(
//    input  CLK,
//    input  EN,
//    output tick );

//    reg [26:0] slow_cnt = 0;
//    reg        slow_tick = 0;
//    always @(posedge CLK)
//        if (slow_cnt == SLOW_COUNT - 1) begin
//            slow_cnt  <= 0;
//            slow_tick <= 1'b1;
//        end
//        else begin
//            slow_cnt  <= slow_cnt + 1;
//            slow_tick <= 1'b0;
//        end

//    assign tick = EN ? slow_tick : 1'b0;
//endmodule

//module DFF (
//    input  CLK,
//    input  EN,
//    input  D,
//    output reg Q,
//    output QN );

//    initial Q = 1'b0;           

//    always @ (posedge CLK) begin
//        if (EN == 1) begin
//            Q <= D;
//        end
//    end
//    assign QN = ~Q;
//endmodule

//module string_writer(
//    input wire clk,
//    input wire reset,
    
//    input wire start,               // Pulse high for 1 cycle to begin printing the string
//    input wire [5:0] start_row,     // The row to print at (0-29)
//    input wire [6:0] start_col,     // The column to print at (0-79)
    
//    output reg we,
//    output reg [11:0] write_addr,
//    output reg [6:0] din
//);

//    function automatic [11:0] reunion_addr(input [5:0] r, input [6:0] c);
//        begin
//            reunion_addr = (r * 80) + c; 
//        end
//    endfunction

//    reg [5:0] index = 0;
//    reg done = 1;                   // Start off done (idle)
//    reg [5:0] active_row = 0;
//    reg [6:0] active_col = 0;

//    initial begin
//        index      = 0;
//        done       = 1'b1; // Crucial: Keeps the module from running on boot
//        active_row = 0;
//        active_col = 0;
//        we         = 1'b0;
//        write_addr = 12'd0;
//        din        = 7'h00;
//    end

//    always @(posedge clk) begin
//        if (reset) begin
//            index      <= 0;
//            we         <= 0;
//            write_addr <= 0;
//            din        <= 0;
//            done       <= 1;
//        end else if (start && done) begin
//            // Capture the location inputs when triggered
//            active_row <= start_row;
//            active_col <= start_col;
//            index      <= 0;
//            done       <= 0;
//            we         <= 0;
//        end else if (!done) begin
//            we <= 1'b1;
            
//            // Calculate position relative to where we captured the start parameters
//            write_addr <= reunion_addr(active_row, active_col + index);

//            // Fetch the character based on index
//            case (index)
//                6'd0:  din <= 7'h41; // 'A'
//                6'd1:  din <= 7'h42; // 'B'
//                6'd2:  din <= 7'h43; // 'C'
//                6'd3:  din <= 7'h44; // 'D'
//                6'd4:  din <= 7'h45; // 'E'
//                6'd5:  din <= 7'h46; // 'F'
//                6'd6:  din <= 7'h47; // 'G'
//                6'd7:  din <= 7'h48; // 'H'
//                6'd8:  din <= 7'h49; // 'I'
//                6'd9:  din <= 7'h4A; // 'J'
//                6'd10: din <= 7'h4B; // 'K'
//                6'd11: din <= 7'h4C; // 'L'
//                6'd12: din <= 7'h4D; // 'M'
//                6'd13: din <= 7'h4E; // 'N'
//                6'd14: din <= 7'h4F; // 'O'
//                6'd15: din <= 7'h50; // 'P'
//                6'd16: din <= 7'h51; // 'Q'
//                6'd17: din <= 7'h52; // 'R'
//                6'd18: din <= 7'h53; // 'S'
//                6'd19: din <= 7'h54; // 'T'
//                6'd20: din <= 7'h55; // 'U'
//                6'd21: din <= 7'h56; // 'V'
//                6'd22: din <= 7'h57; // 'W'
//                6'd23: din <= 7'h58; // 'X'
//                6'd24: din <= 7'h59; // 'Y'
//                6'd25: din <= 7'h5A; // 'Z'
//                6'd26: din <= 7'h30; // '0'
//                6'd27: din <= 7'h31; // '1'
//                6'd28: din <= 7'h32; // '2'
//                6'd29: din <= 7'h33; // '3'
//                6'd30: din <= 7'h34; // '4'
//                6'd31: din <= 7'h35; // '5'
//                6'd32: din <= 7'h36; // '6'
//                6'd33: din <= 7'h37; // '7'
//                6'd34: din <= 7'h38; // '8'
//                6'd35: din <= 7'h39; // '9'
//                6'd36: din <= 7'h5B; // '['
//                6'd37: din <= 7'h5C; // '\'
//                6'd38: din <= 7'h5D; // ']'
//                6'd39: din <= 7'h5E; // '^'
//                default: begin
//                    we   <= 1'b0; 
//                    done <= 1'b1; // Finished string loop
//                end
//            endcase
            
//            index <= index + 1;
//        end else begin
//            we <= 1'b0; 
//        end
//    end
//endmodule



//module text_buffer(
//    input wire clk,
    
//    // Read Port (VGA)
//    input wire [9:0] xpos,
//    input wire [9:0] ypos,
//    output reg [6:0] character, 

//    // Write Port (External from main_system)
//    input wire we,              
//    input wire [11:0] write_addr, 
//    input wire [6:0] din        
//);
//    // 80 columns x 30 rows = 2400 character slots
//    reg [6:0] video_ram [0:2399]; 

//    // Convert VGA pixel coordinates to grid cells
//    wire [6:0] col = xpos[9:3]; // xpos / 8
//    wire [5:0] row = ypos[9:4]; // ypos / 16
//    wire [11:0] read_addr = (row << 6) + (row << 4) + col;

//    // Fill screen with spaces (ASCII 7'h20) so it's clean and blank at start
//    integer i;
//    initial begin
//        for (i = 0; i < 2400; i = i + 1) begin
//            video_ram[i] = 7'h20; // 7'h20 is an empty space character
//        end
//    end

//    // Dual-port synchronous RAM operation
//    always @(posedge clk) begin
//        // Read port for VGA
//        character <= video_ram[read_addr];
        
//        // Write port for your logic
//        if (we) begin
//            video_ram[write_addr] <= din;
//        end
//    end
//endmodule



`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: UTSA
// Engineer: Morton
// 
// Create Date: 11/08/2024 02:33:37 PM

//////////////////////////////////////////////////////////////////////////////////


module BBa(clk100,sw,seg,disp,PWM,Trig,Echo);
    input clk100;
    input [15:0] sw;
    output  [7:0] seg;
    output  [7:0] disp;
    output PWM;
    output Trig;
    input Echo;

    reg [31:0]count;
    reg [3:0] NextState;
    wire [3:0] State;
    reg RTrig;
    reg [31:0] RPeriod;
    wire [31:0] Period;

    assign State = NextState;
    assign Trig = RTrig;

    initial begin
        NextState <= 4'h0;
        last_error <= 33'h0;
        i_accumulator <= 40'h0;
    end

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

