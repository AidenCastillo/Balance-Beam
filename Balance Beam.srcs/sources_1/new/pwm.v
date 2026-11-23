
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
