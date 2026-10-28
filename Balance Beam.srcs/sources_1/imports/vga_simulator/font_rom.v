module font_rom (
    input clk,
    input [6:0] character,
    input [3:0] font_row,
    output reg [7:0] rom_data
);
    reg [7:0] rom [0:2047];

    initial begin
        // Looks for a local file in your simulation directory or Vivado project directory
        $readmemh("font_data.hex", rom); 
    end

    always @(posedge clk) begin
        rom_data <= rom[{character, font_row}];
    end
endmodule
