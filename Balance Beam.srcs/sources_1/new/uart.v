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

module uart_telemetry_link #(
    parameter CLKS_PER_BIT = 10417 // 100 MHz / 9600 baud
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        rx_serial,
    output wire        tx_serial,

    input  wire        send_telemetry,
    input  wire [3:0]  boot_state,
    input  wire        calibration_done,
    input  wire [31:0] echo_ticks,
    input  wire [31:0] target_ticks,
    input  wire [31:0] active_pwm,

    output reg         target_valid = 1'b0,
    output wire [31:0] target_ticks_out,

    output reg kp_valid = 1'b0,
    output reg ki_valid = 1'b0,
    output reg kd_valid = 1'b0,
    output wire [31:0] gain_out
);
    wire       rx_dv;
    wire [7:0] rx_byte;
    wire       tx_active;
    wire       tx_done;

    reg        tx_dv   = 1'b0;
    reg [7:0]  tx_byte = 8'h00;

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
        .i_clk       (clk),
        .i_rst_n     (rst_n),
        .i_rx_serial (rx_serial),
        .o_rx_dv     (rx_dv),
        .o_rx_byte   (rx_byte)
    );

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .i_clk       (clk),
        .i_rst_n     (rst_n),
        .i_tx_dv     (tx_dv),
        .i_tx_byte   (tx_byte),
        .o_tx_active (tx_active),
        .o_tx_serial (tx_serial),
        .o_tx_done   (tx_done)
    );
    localparam [1:0] RX_WAIT_SYNC = 2'd0,
                     RX_HIGH_BYTE = 2'd1,
                     RX_LOW_BYTE  = 2'd2;

    reg [1:0] rx_state = RX_WAIT_SYNC;
    reg [7:0] rx_cmd = 8'h00;
    reg [15:0] rx_data = 16'd0;

    // Scale 16-bit incoming value back up by 8 (<< 3) to match 100 MHz ticks
    assign target_ticks_out = {13'd0, rx_data, 3'b000};
    assign gain_out = {16'd0, rx_data};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_state      <= RX_WAIT_SYNC;
            rx_data       <= 16'd0;
            rx_cmd        <= 8'h00;
            target_valid  <= 1'b0;
            kp_valid      <= 1'b0;
            ki_valid      <= 1'b0;
            kd_valid      <= 1'b0;
        end else begin
            target_valid <= 1'b0; // Single-cycle strobe
            kp_valid     <= 1'b0;
            ki_valid     <= 1'b0;
            kd_valid     <= 1'b0;

            if (rx_dv) begin
                case (rx_state)
                    RX_WAIT_SYNC: begin
                        if (rx_byte == 8'h55 || rx_byte == 8'h56 || rx_byte == 8'h57 || rx_byte == 8'h58) begin
                            rx_cmd   <= rx_byte;
                            rx_state <= RX_HIGH_BYTE;
                        end
                    end

                    RX_HIGH_BYTE: begin
                        rx_data[15:8] <= rx_byte;
                        rx_state      <= RX_LOW_BYTE;
                    end

                    RX_LOW_BYTE: begin
                        rx_data[7:0] <= rx_byte;
                        case (rx_cmd)
                            8'h55: target_valid <= 1'b1;
                            8'h56: kp_valid     <= 1'b1;
                            8'h57: ki_valid     <= 1'b1;
                            8'h58: kd_valid     <= 1'b1;
                        endcase
                        rx_state <= RX_WAIT_SYNC;
                    end

                    default: rx_state <= RX_WAIT_SYNC;
                endcase
            end
        end
    end
    
    localparam [3:0] TX_IDLE      = 4'd0,
                     TX_SEND_B0   = 4'd1,
                     TX_SEND_B7   = 4'd8,
                     TX_WAIT_DONE = 4'd9;

    reg [3:0]  tx_state  = TX_IDLE;
    reg [63:0] tx_buffer = 64'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_state  <= TX_IDLE;
            tx_dv     <= 1'b0;
            tx_byte   <= 8'h00;
            tx_buffer <= 64'd0;
        end else begin
            tx_dv <= 1'b0; // Single-cycle strobe

            case (tx_state)
                TX_IDLE: begin
                    if (send_telemetry && !tx_active) begin
                        tx_buffer <= {
                            8'hAA,                                  // Byte 0: Sync Header
                            {boot_state, calibration_done, 3'b000}, // Byte 1: Status Flags
                            echo_ticks[18:3],                       // Bytes 2-3: Ball Ticks / 8
                            target_ticks[18:3],                     // Bytes 4-5: Setpoint Ticks / 8
                            active_pwm[17:2]                        // Bytes 6-7: Servo PWM / 4
                        };
                        tx_state <= TX_SEND_B0;
                    end
                end

                4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6, 4'd7, TX_SEND_B7: begin
                    if (!tx_active && !tx_dv) begin
                        tx_byte   <= tx_buffer[63:56];
                        tx_dv     <= 1'b1;
                        tx_buffer <= {tx_buffer[55:0], 8'h00};
                        tx_state  <= tx_state + 4'd1;
                    end
                end

                TX_WAIT_DONE: begin
                    if (tx_done)
                        tx_state <= TX_IDLE;
                end

                default: tx_state <= TX_IDLE;
            endcase
        end
    end

endmodule
