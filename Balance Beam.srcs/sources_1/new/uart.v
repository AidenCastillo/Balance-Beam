`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/16/2026 02:55:26 PM
// Design Name: 
// Module Name: uart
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
module uart_tx #(
    parameter CLKS_PER_BIT = 868
)(
    input  wire       i_clk,
    input  wire       i_rst_n,
    input  wire       i_tx_dv,      // Pulse high for 1 clock to start transmission
    input  wire [7:0] i_tx_byte,    // Byte to transmit
    output reg        o_tx_active,  // High while transmitting
    output reg        o_tx_serial,  // Serial TX line
    output reg        o_tx_done     // Pulses high for 1 clock when finished
);

    localparam [1:0] IDLE  = 2'b00,
                     START = 2'b01,
                     DATA  = 2'b10,
                     STOP  = 2'b11;

    reg [1:0]  r_state     = IDLE;
    reg [15:0] r_clk_count = 0;
    reg [2:0]  r_bit_index = 0;
    reg [7:0]  r_tx_data   = 0;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_state     <= IDLE;
            o_tx_active <= 1'b0;
            o_tx_serial <= 1'b1;
            o_tx_done   <= 1'b0;
            r_clk_count <= 0;
            r_bit_index <= 0;
        end else begin
            o_tx_done <= 1'b0; // Default low

            case (r_state)
                IDLE: begin
                    o_tx_serial <= 1'b1; // Idle high
                    o_tx_active <= 1'b0;
                    r_clk_count <= 0;
                    r_bit_index <= 0;

                    if (i_tx_dv) begin
                        o_tx_active <= 1'b1;
                        r_tx_data   <= i_tx_byte;
                        r_state     <= START;
                    end
                end

                START: begin
                    o_tx_serial <= 1'b0; // Start bit is 0
                    if (r_clk_count < CLKS_PER_BIT - 1) begin
                        r_clk_count <= r_clk_count + 1;
                    end else begin
                        r_clk_count <= 0;
                        r_state     <= DATA;
                    end
                end

                DATA: begin
                    o_tx_serial <= r_tx_data[r_bit_index];
                    if (r_clk_count < CLKS_PER_BIT - 1) begin
                        r_clk_count <= r_clk_count + 1;
                    end else begin
                        r_clk_count <= 0;
                        if (r_bit_index < 7) begin
                            r_bit_index <= r_bit_index + 1;
                        end else begin
                            r_bit_index <= 0;
                            r_state     <= STOP;
                        end
                    end
                end

                STOP: begin
                    o_tx_serial <= 1'b1; // Stop bit is 1
                    if (r_clk_count < CLKS_PER_BIT - 1) begin
                        r_clk_count <= r_clk_count + 1;
                    end else begin
                        o_tx_done   <= 1'b1;
                        o_tx_active <= 1'b0;
                        r_clk_count <= 0;
                        r_state     <= IDLE;
                    end
                end

                default: r_state <= IDLE;
            endcase
        end
    end
endmodule

module uart_rx #(
    parameter CLKS_PER_BIT = 868
)(
    input  wire       i_clk,
    input  wire       i_rst_n,
    input  wire       i_rx_serial,  // Serial RX line
    output reg        o_rx_dv,      // Pulses high for 1 clock when byte is ready
    output reg  [7:0] o_rx_byte     // Received byte
);

    localparam [1:0] IDLE  = 2'b00,
                     START = 2'b01,
                     DATA  = 2'b10,
                     STOP  = 2'b11;

    reg [1:0]  r_state     = IDLE;
    reg [15:0] r_clk_count = 0;
    reg [2:0]  r_bit_index = 0;
    reg        r_rx_sync1  = 1'b1;
    reg        r_rx_sync2  = 1'b1;

    // Double-register input to avoid metastability
    always @(posedge i_clk) begin
        r_rx_sync1 <= i_rx_serial;
        r_rx_sync2 <= r_rx_sync1;
    end

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_state     <= IDLE;
            o_rx_dv     <= 1'b0;
            o_rx_byte   <= 8'd0;
            r_clk_count <= 0;
            r_bit_index <= 0;
        end else begin
            o_rx_dv <= 1'b0; // Default low

            case (r_state)
                IDLE: begin
                    r_clk_count <= 0;
                    r_bit_index <= 0;
                    if (r_rx_sync2 == 1'b0) begin // Start bit detected
                        r_state <= START;
                    end
                end

                // Check middle of start bit to confirm it is still low
                START: begin
                    if (r_clk_count == (CLKS_PER_BIT - 1) / 2) begin
                        if (r_rx_sync2 == 1'b0) begin
                            r_clk_count <= 0;
                            r_state     <= DATA;
                        end else begin
                            r_state <= IDLE; // False start (glitch)
                        end
                    end else begin
                        r_clk_count <= r_clk_count + 1;
                    end
                end

                // Sample each data bit at the center of the bit period
                DATA: begin
                    if (r_clk_count < CLKS_PER_BIT - 1) begin
                        r_clk_count <= r_clk_count + 1;
                    end else begin
                        r_clk_count            <= 0;
                        o_rx_byte[r_bit_index] <= r_rx_sync2;

                        if (r_bit_index < 7) begin
                            r_bit_index <= r_bit_index + 1;
                        end else begin
                            r_bit_index <= 0;
                            r_state     <= STOP;
                        end
                    end
                end

                // Wait for middle of stop bit before asserting data valid
                STOP: begin
                    if (r_clk_count < CLKS_PER_BIT - 1) begin
                        r_clk_count <= r_clk_count + 1;
                    end else begin
                        o_rx_dv     <= 1'b1;
                        r_clk_count <= 0;
                        r_state     <= IDLE;
                    end
                end

                default: r_state <= IDLE;
            endcase
        end
    end
endmodule
