`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/16/2026 02:57:53 PM
// Design Name: 
// Module Name: uart_tb
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module uart_tb;

    // Testbench Parameters (Fast simulation: 10 clocks per bit)
    parameter CLK_PERIOD   = 20; // 50 MHz clock (20 ns period)
    parameter CLKS_PER_BIT = 10;

    // Testbench Signals
    reg        r_clk     = 0;
    reg        r_rst_n   = 0;
    reg        r_tx_dv   = 0;
    reg  [7:0] r_tx_byte = 8'h00;

    wire       w_tx_active;
    wire       w_tx_serial;
    wire       w_tx_done;
    wire       w_rx_dv;
    wire [7:0] w_rx_byte;

    // 1. Instantiate UART Transmitter
    uart_tx #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) u_uart_tx (
        .i_clk       (r_clk),
        .i_rst_n     (r_rst_n),
        .i_tx_dv     (r_tx_dv),
        .i_tx_byte   (r_tx_byte),
        .o_tx_active (w_tx_active),
        .o_tx_serial (w_tx_serial),
        .o_tx_done   (w_tx_done)
    );

    // 2. Instantiate UART Receiver (Loopback: o_tx_serial -> i_rx_serial)
    uart_rx #(
        .CLKS_PER_BIT(CLKS_PER_BIT)
    ) u_uart_rx (
        .i_clk       (r_clk),
        .i_rst_n     (r_rst_n),
        .i_rx_serial (w_tx_serial),
        .o_rx_dv     (w_rx_dv),
        .o_rx_byte   (w_rx_byte)
    );

    // 3. Clock Generation (50 MHz)
    always #(CLK_PERIOD / 2) r_clk = ~r_clk;

    // 4. Reusable Task to Send a Byte and Verify Reception
    task send_and_check_byte;
        input [7:0] data_to_send;
        begin
            // Trigger transmission on rising clock edge
            @(posedge r_clk);
            r_tx_byte <= data_to_send;
            r_tx_dv   <= 1'b1;
            @(posedge r_clk);
            r_tx_dv   <= 1'b0;

            // Wait for receiver to assert data valid
            @(posedge w_rx_dv);

            // Check received byte against transmitted byte
            if (w_rx_byte == data_to_send) begin
                $display("[PASS] Time %0t ns: Sent 0x%02h, Received 0x%02h", 
                         $time, data_to_send, w_rx_byte);
            end else begin
                $display("[FAIL] Time %0t ns: Sent 0x%02h, Received 0x%02h", 
                         $time, data_to_send, w_rx_byte);
            end

            // Wait a bit before next transfer
            repeat (CLKS_PER_BIT * 2) @(posedge r_clk);
        end
    endtask

    // 5. Main Stimulus Sequence
    initial begin
        // Optional: Dump waveforms for GTKWave / ModelSim
        // $dumpfile("uart_tb.vcd");
        // $dumpvars(0, uart_tb);

        $display("--- Starting UART Loopback Test ---");

        // Apply Reset
        r_rst_n = 1'b0;
        repeat (5) @(posedge r_clk);
        r_rst_n = 1'b1;
        repeat (5) @(posedge r_clk);

        // Send test patterns
        send_and_check_byte(8'h55); // Alternating bits: 01010101
        send_and_check_byte(8'hA3); // Random byte:      10100011
        send_and_check_byte(8'h00); // All zeros:        00000000
        send_and_check_byte(8'hFF); // All ones:         11111111

        $display("--- UART Loopback Test Complete ---");
        $finish;
    end

endmodule
