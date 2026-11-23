`timescale 1ns / 1ps

module tb_BBa;

    // =========================================================================
    // 1. Parameters & Timing Constants (100 MHz Clock)
    // =========================================================================
    localparam CLK_PERIOD_NS = 10;          // 100 MHz
    localparam CLKS_PER_BIT  = 10417;       // 9600 baud
    localparam BIT_PERIOD_NS = CLKS_PER_BIT * CLK_PERIOD_NS; // ~104,170 ns
    localparam TICKS_PER_CM  = 5800;        // 58 us / cm

    // =========================================================================
    // 2. DUT Signals
    // =========================================================================
    reg         clk100      = 1'b0;
    reg         CPU_RESETN  = 1'b0;
    reg  [15:0] sw          = 16'd0;
    reg         btnc        = 1'b0;
    reg         btnl        = 1'b0;
    reg         btnr        = 1'b0;
    reg         Echo        = 1'b0;
    reg         UART_TXD_IN = 1'b1; // UART idle high

    wire        Trig;
    wire        PWM;
    wire        UART_TXD;
    wire [7:0]  LED;
    wire [7:0]  seg;
    wire [7:0]  disp;
    wire [3:0]  VGA_R, VGA_G, VGA_B;
    wire        VGA_HS, VGA_VS;

    // Simulated physical ball position in cm (controlled by testbench)
    real sim_ball_cm = 29.5;
    integer error_count = 0;

    // =========================================================================
    // 3. Instantiate Device Under Test (BBa)
    // =========================================================================
    BBa dut (
        .clk100      (clk100),
        .sw          (sw),
        .seg         (seg),
        .disp        (disp),
        .PWM         (PWM),
        .Trig        (Trig),
        .Echo        (Echo),
        .btnc        (btnc),
        .btnl        (btnl),
        .btnr        (btnr),
        .UART_TXD    (UART_TXD),
        .UART_TXD_IN (UART_TXD_IN),
        .LED         (LED),
        .CPU_RESETN  (CPU_RESETN),
        .VGA_R       (VGA_R),
        .VGA_G       (VGA_G),
        .VGA_B       (VGA_B),
        .VGA_HS      (VGA_HS),
        .VGA_VS      (VGA_VS)
    );

    // 100 MHz System Clock
    always #(CLK_PERIOD_NS / 2) clk100 = ~clk100;

    // =========================================================================
    // 4. Behavioral Ultrasonic Sensor Model (HC-SR04)
    // =========================================================================
    // Automatically responds to every Trig pulse with an Echo pulse width
    // matching `sim_ball_cm * 58 us`.
    integer echo_duration_ns;
    always @(negedge Trig) begin
        // Short acoustic burst delay (~200 us) before Echo rises
        #200_000;
        echo_duration_ns = $rtoi(sim_ball_cm * 58000.0);
        if (echo_duration_ns > 0) begin
            Echo = 1'b1;
            #(echo_duration_ns);
            Echo = 1'b0;
        end
    end

    // =========================================================================
    // 5. UART Helper Tasks (PC <-> FPGA @ 9600 Baud)
    // =========================================================================
    // Send 1 byte from PC to FPGA (UART_TXD_IN)
    task uart_send_byte(input [7:0] data);
        integer i;
        begin
            UART_TXD_IN = 1'b0; // Start bit
            #(BIT_PERIOD_NS);
            for (i = 0; i < 8; i = i + 1) begin
                UART_TXD_IN = data[i];
                #(BIT_PERIOD_NS);
            end
            UART_TXD_IN = 1'b1; // Stop bit
            #(BIT_PERIOD_NS);
        end
    endtask

    // Send 3-byte target command: [0x55] [Target_Hi] [Target_Lo]
    task send_uart_target_cm(input real target_cm);
        integer ticks_full;
        reg [15:0] ticks_div8;
        begin
            ticks_full = $rtoi(target_cm * 5800.0);
            ticks_div8 = ticks_full >> 3;
            $display("[%0t ms] UART TX -> Sending target %.2f cm (raw 16-bit = %0d)",
                     $time / 1_000_000, target_cm, ticks_div8);
            uart_send_byte(8'h55);
            uart_send_byte(ticks_div8[15:8]);
            uart_send_byte(ticks_div8[7:0]);
            // Wait a few clock cycles for parser strobe to settle
            #(CLK_PERIOD_NS * 20);
        end
    endtask

    // Receive 1 byte from FPGA (UART_TXD)
    task uart_recv_byte(output [7:0] data);
        integer i;
        begin
            @(negedge UART_TXD);          // Wait for start bit edge
            #(BIT_PERIOD_NS / 2);         // Move to middle of start bit
            #(BIT_PERIOD_NS);             // Move to middle of bit 0
            for (i = 0; i < 8; i = i + 1) begin
                data[i] = UART_TXD;
                #(BIT_PERIOD_NS);
            end
        end
    endtask

    // Background Telemetry Monitor: decodes 8-byte [0xAA] packets from FPGA
    reg [7:0] rx_pkt [0:7];
    integer telemetry_packets_received = 0;
    initial begin : telemetry_monitor
        reg [7:0] b;
        integer idx;
        real rx_echo_cm, rx_target_cm, rx_pwm_us;
        @(posedge CPU_RESETN);
        forever begin
            uart_recv_byte(b);
            if (b == 8'hAA) begin
                rx_pkt[0] = b;
                for (idx = 1; idx < 8; idx = idx + 1) begin
                    uart_recv_byte(rx_pkt[idx]);
                end
                telemetry_packets_received = telemetry_packets_received + 1;
                rx_echo_cm   = ({rx_pkt[2], rx_pkt[3]} * 8.0) / 5800.0;
                rx_target_cm = ({rx_pkt[4], rx_pkt[5]} * 8.0) / 5800.0;
                rx_pwm_us    = ({rx_pkt[6], rx_pkt[7]} * 4.0) / 100.0;

                // Print every 10th packet during long calibration, and every packet after
                if (dut.calibration_done || (telemetry_packets_received % 15 == 0)) begin
                    $display("[%0t ms] UART RX <- Pkt #%0d | Boot=%0d Calib=%0b | Ball=%.2f cm | Target=%.2f cm | PWM=%.1f us",
                             $time / 1_000_000, telemetry_packets_received,
                             rx_pkt[1][7:4], rx_pkt[1][3],
                             rx_echo_cm, rx_target_cm, rx_pwm_us);
                end
            end
        end
    end

    // =========================================================================
    // 6. Helper Tasks for Buttons, PWM Measurement & Assertions
    // =========================================================================
    task press_button(input integer btn_id); // 0=BTNC, 1=BTNL, 2=BTNR
        begin
            case (btn_id)
                0: btnc = 1'b1;
                1: btnl = 1'b1;
                2: btnr = 1'b1;
            endcase
            // Hold for 10.5 ms to pass 10 ms debouncer
            #10_500_000;
            btnc = 1'b0;
            btnl = 1'b0;
            btnr = 1'b0;
            #2_000_000;
        end
    endtask

    task measure_pwm_us(output real pulse_us);
        time t_rise, t_fall;
        begin
            @(posedge PWM);
            t_rise = $time;
            @(negedge PWM);
            t_fall = $time;
            pulse_us = (t_fall - t_rise) / 1000.0;
        end
    endtask

    task check_ticks(input [8*36-1:0] label, input [31:0] actual, input [31:0] expected, input [31:0] tol);
        begin
            if ((actual > expected + tol) || (actual + tol < expected)) begin
                $display("FAIL [%s]: Expected ~%0d ticks (%.2f cm), got %0d ticks (%.2f cm)",
                         label, expected, expected / 5800.0, actual, actual / 5800.0);
                error_count = error_count + 1;
            end else begin
                $display("PASS [%s]: %0d ticks (%.2f cm)", label, actual, actual / 5800.0);
            end
        end
    endtask

    // =========================================================================
    // 7. Main Test Sequence
    // =========================================================================
    real measured_pwm_us;
    reg [31:0] prev_target;

    initial begin
        $display("==========================================================");
        $display(" Starting Full System Simulation for BBa");
        $display("==========================================================");

        // --- TEST 1: Power-On Reset ---
        CPU_RESETN = 1'b0;
        #1000;
        CPU_RESETN = 1'b1;
        $display("[%0t ms] Reset released. Running startup calibration...", $time / 1_000_000);

        // --- TEST 2: Startup Auto-Calibration Sequence (~9.1 seconds) ---
        // Simulate ball rolling toward sensor (~5.0 cm) during boot_state 0/1
        sim_ball_cm = 5.0;
        wait (dut.boot_state == 4'd2);
        $display("[%0t ms] Calibration Near Bound captured: MIN_DIST_TICKS = %0d (%.2f cm)",
                 $time / 1_000_000, dut.MIN_DIST_TICKS, dut.MIN_DIST_TICKS / 5800.0);

        // Simulate ball rolling away from sensor (~50.0 cm) during boot_state 2/3
        sim_ball_cm = 50.0;
        wait (dut.boot_state == 4'd4);
        $display("[%0t ms] Calibration Far Bound captured: MAX_BOUND_TICKS = %0d (%.2f cm)",
                 $time / 1_000_000, dut.MAX_BOUND_TICKS, dut.MAX_BOUND_TICKS / 5800.0);

        // Place ball near center (~29.5 cm) as beam levels
        sim_ball_cm = 29.5;
        wait (dut.calibration_done == 1'b1);
        $display("[%0t ms] PASS: Calibration completed! Entering closed-loop PD control.", $time / 1_000_000);

        // --- TEST 3: UART RX Target Commands & Safety Clamping ---
        $display("\n--- Testing UART RX Setpoint Commands ---");
        // 3a. Valid command: 40.0 cm -> 232,000 ticks
        send_uart_target_cm(40.0);
        check_ticks("UART Valid 40.0 cm", dut.Modified_TICKS, 32'd232000, 32'd16);

        // 3b. Under-range command: 0.5 cm -> should clamp to SAFE_MIN_TICKS (11,600 = 2.0 cm)
        send_uart_target_cm(0.5);
        check_ticks("UART Under-Range Clamp (2.0 cm)", dut.Modified_TICKS, 32'd11600, 32'd0);

        // 3c. Over-range command: 65.0 cm -> should clamp to SAFE_MAX_TICKS (330,600 = 57.0 cm)
send_uart_target_cm(65.0);
check_ticks("UART Over-Range Clamp (57.0 cm)", dut.Modified_TICKS, 32'd330600, 32'd0);
// Restore center target (29.5 cm)
send_uart_target_cm(29.5);
check_ticks("UART Restore Center 29.5 cm", dut.Modified_TICKS, 32'd171100, 32'd16);
// --- TEST 4: Pushbutton Setpoint Nudging (BTNR / BTNL) ---
$display("\n--- Testing Debounced Pushbuttons (BTNR / BTNL) ---");
prev_target = dut.Modified_TICKS;
press_button(2); // BTNR (+1.0 cm = +5800 ticks)
check_ticks("BTNR +1 cm step", dut.Modified_TICKS, prev_target + TICKS_PER_CM, 32'd0);
press_button(1); // BTNL (-1.0 cm = -5800 ticks)
check_ticks("BTNL -1 cm step", dut.Modified_TICKS, prev_target, 32'd0);
// --- TEST 5: Closed-Loop PD Response & Servo PWM Pulse Width ---
$display("\n--- Testing PD Control & PWM Output ---");
// Ball is too close (10.0 cm < 29.5 cm target) -> positive error -> PWM > 1500 us
sim_ball_cm = 10.0;
#130_000_000; // Wait 2 full 60ms ultrasonic sample cycles
measure_pwm_us(measured_pwm_us);
$display("Ball at 10.0 cm (Target 29.5 cm) -> Measured PWM = %.2f us", measured_pwm_us);
if (measured_pwm_us <= 1500.0 || measured_pwm_us > 1605.0) begin
$display("FAIL [PD Positive Tilt]: Expected PWM in (1500, 1600] us, got %.2f us", measured_pwm_us);
error_count = error_count + 1;
end else begin
$display("PASS [PD Positive Tilt]: PWM clamped properly at %.2f us", measured_pwm_us);
end
// Ball is too far (48.0 cm > 29.5 cm target) -> negative error -> PWM < 1500 us
sim_ball_cm = 48.0;
#130_000_000;
measure_pwm_us(measured_pwm_us);
$display("Ball at 48.0 cm (Target 29.5 cm) -> Measured PWM = %.2f us", measured_pwm_us);
if (measured_pwm_us >= 1500.0 || measured_pwm_us < 1395.0) begin
$display("FAIL [PD Negative Tilt]: Expected PWM in [1400, 1500) us, got %.2f us", measured_pwm_us);
error_count = error_count + 1;
end else begin
$display("PASS [PD Negative Tilt]: PWM clamped properly at %.2f us", measured_pwm_us);
end
// --- TEST 6: Manual Override Switch sw ---
$display("\n--- Testing Manual Override Switch sw ---");
sw = 1'b1;
#15_000_000;
measure_pwm_us(measured_pwm_us);
$display("sw=1 -> Measured PWM = %.2f us (Expected 1200.0 us)", measured_pwm_us);
if (measured_pwm_us < 1195.0 || measured_pwm_us > 1205.0) begin
$display("FAIL [sw Override]: Expected 1200 us, got %.2f us", measured_pwm_us);
error_count = error_count + 1;
end else begin
$display("PASS [sw Override]: 1200 us");
end
sw = 1'b0;
// --- TEST 7: Soft Reset Button (BTNC) ---
$display("\n--- Testing Soft Reset Button (BTNC) ---");
press_button(0); // BTNC
if (dut.calibration_done !== 1'b0) begin
$display("FAIL [BTNC Reset]: calibration_done did not clear");
error_count = error_count + 1;
end else begin
$display("PASS [BTNC Reset]: Controller reset back to calibration state");
end
// --- Summary ---
$display("\n==========================================================");
$display(" Simulation Complete | Telemetry Packets RX: %0d | Errors: %0d",
telemetry_packets_received, error_count);
$display("==========================================================");
$finish;
end
endmodule