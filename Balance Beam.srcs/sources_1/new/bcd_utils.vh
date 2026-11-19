// Binary to BCD
function [15:0] bin2bcd14(input [13:0] bin);
    integer i;
    reg [15:0] bcd;
    begin
        bcd = 16'd0;
        for (i = 13; i >= 0; i = i - 1) begin
            if (bcd[3:0]   >= 5) bcd[3:0]   = bcd[3:0]   + 4'd3;
            if (bcd[7:4]   >= 5) bcd[7:4]   = bcd[7:4]   + 4'd3;
            if (bcd[11:8]  >= 5) bcd[11:8]  = bcd[11:8]  + 4'd3;
            if (bcd[15:12] >= 5) bcd[15:12] = bcd[15:12] + 4'd3;
            bcd = {bcd[14:0], bin[i]};
        end
        bin2bcd14 = bcd;
    end
endfunction
