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
