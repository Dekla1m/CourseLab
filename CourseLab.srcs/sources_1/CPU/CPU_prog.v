`timescale 1ns / 1ps

module CPU_prog(
    input clk, rst,
    input [9:0] TX_DATA,
    input TX_VALID,
    input prog_en,
    output reg [9:0] prog_pc,
    output reg [31:0] prog_data,
    output reg prog_cmd_ready,
    output reg finish,
    // Импульс сброса рабочей части; на rst самого программатора не подавать.
    output reg work_rst_req,
    output TX_READY
    );

    reg [3:0] state;
    reg [2:0] counter_TX; 
    reg [15:0] quantity_cmd;
    reg mem_finish;
    
    
    localparam IDLE = 0, COUNT_PROG = 1, INPUT_CMD = 2, 
    CMD_OUTPUT = 3, PC_INCR = 4, PROG_FINISH = 5, RESET_WORK = 6;

    assign TX_READY = !rst && ((state == INPUT_CMD) || (state == COUNT_PROG));
     
    always @(posedge clk) begin
        if (rst) begin
            prog_pc <= 10'b0;
            prog_data <= 32'b0;
            prog_cmd_ready <= 1'b0;
            counter_TX <= 3'b0;
            state <= IDLE;
            mem_finish <= 1'b0;
            finish <= 1'b0;
            work_rst_req <= 1'b0;
        end else begin
            work_rst_req <= 1'b0;
            case(state)
                IDLE: begin
                    if (prog_en && !mem_finish) begin
                        prog_pc <= 10'b0;
                        prog_data <= 32'b0;
                        prog_cmd_ready <= 1'b0;
                        counter_TX <= 3'b0;
                        work_rst_req <= 1'b1;
                        state <= RESET_WORK;
                    end
                    else if (!prog_en && mem_finish) begin
                        mem_finish <= 1'b0;
                    end
                    
                end
                
                // Один полный такт запроса сброса без приёма входных байтов.
                RESET_WORK: begin
                    state <= COUNT_PROG;
                end

                COUNT_PROG: begin
                    if (TX_VALID) begin
                        quantity_cmd <= {quantity_cmd[7:0], TX_DATA[7:0]};
                        if (counter_TX == 1) begin
                            state <= INPUT_CMD;
                            counter_TX <= 1'b0;
                        end else 
                            counter_TX <= counter_TX + 1'b1;
                    end
                end
                
                INPUT_CMD: begin
                    if (TX_VALID) begin
                        prog_data <= {prog_data[23:0], TX_DATA[7:0]};
                        counter_TX <= counter_TX + 1'b1;
                        if (counter_TX == 3)
                            state <= CMD_OUTPUT;
                    end
                end
                
                CMD_OUTPUT: begin
                    prog_cmd_ready <= 1'b1;
                    counter_TX <= 1'b0;
                    if (({6'b0, prog_pc} + 16'b1) == quantity_cmd)
                        state <= PROG_FINISH;
                    else 
                        state <= PC_INCR;
                end
                
                PC_INCR: begin
                    prog_pc <= prog_pc + 1'b1;
                    state <= INPUT_CMD;
                    prog_cmd_ready <=1'b0;
                end
                
                PROG_FINISH: begin
                    finish <= 1'b1;
                    prog_cmd_ready <=1'b0;
                    if (finish == 1) begin
                        mem_finish <= 1'b1;
                        finish <= 1'b0;
                        state <= IDLE;
                    end    
                end
                
                
            endcase
        end
    end

endmodule