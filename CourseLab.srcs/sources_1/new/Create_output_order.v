`timescale 1ns / 1ps

module Create_output_order(
    input clk,
    input rst,

    // Блок из FIFO результатов
    input [127:0] packet,
    input packet_valid,
    input packet_last,
    output packet_ready,

    // Байтовый поток в TX selector
    output reg [7:0] out_data,
    output reg out_valid,
    output reg out_last,
    input out_ready
);

    localparam [1:0] IDLE     = 2'd0;
    localparam [1:0] SEND_HEX = 2'd1;
    localparam [1:0] SEND_CR  = 2'd2;
    localparam [1:0] SEND_LF  = 2'd3;

    reg [1:0] state;
    reg [127:0] current_packet;
    reg current_last;
    reg [4:0] cnt;

    assign packet_ready = !rst && (state == IDLE);


    // Представление четырёх бит одним символом ASCII
    function [7:0] hex_to_ascii;
        input [3:0] value;

        begin
            if (value < 4'd10)
                hex_to_ascii = 8'h30 + {4'd0, value};
            else
                hex_to_ascii = 8'h41 + {4'd0, value} - 8'd10;
        end
    endfunction


    // Приём блока и последовательная передача символов
    always @(posedge clk)
        if (rst) begin
            state <= IDLE;
            current_packet <= 128'd0;
            current_last <= 1'b0;
            cnt <= 5'd0;
        end
        else
            case (state)
                IDLE: begin
                    if (packet_valid && packet_ready) begin
                        current_packet <= packet;
                        current_last <= packet_last;
                        cnt <= 5'd0;
                        state <= SEND_HEX;
                    end
                end

                SEND_HEX: begin
                    if (out_valid && out_ready) begin
                        // Фиксированный сдвиг: следующая тетрада попадает наверх
                        current_packet <= {current_packet[123:0], 4'd0};

                        if (cnt == 5'd31) begin
                            if (current_last)
                                state <= SEND_CR;
                            else
                                state <= IDLE;
                        end
                        else
                            cnt <= cnt + 5'd1;
                    end
                end

                SEND_CR: begin
                    if (out_valid && out_ready)
                        state <= SEND_LF;
                end

                SEND_LF: begin
                    if (out_valid && out_ready)
                        state <= IDLE;
                end

                default: begin
                    state <= IDLE;
                    current_packet <= 128'd0;
                    current_last <= 1'b0;
                    cnt <= 5'd0;
                end
            endcase


    // Символ и valid сохраняются при остановке приёмника
    // out_last отмечает последний байт всего сообщения - LF
    always @(*) begin
        out_data = 8'd0;
        out_valid = 1'b0;
        out_last = 1'b0;

        if (!rst)
            case (state)
                SEND_HEX: begin
                    out_data = hex_to_ascii(current_packet[127:124]);
                    out_valid = 1'b1;
                end

                SEND_CR: begin
                    out_data = 8'h0D;
                    out_valid = 1'b1;
                end

                SEND_LF: begin
                    out_data = 8'h0A;
                    out_valid = 1'b1;
                    out_last = 1'b1;
                end

                default: begin
                    out_data = 8'd0;
                    out_valid = 1'b0;
                    out_last = 1'b0;
                end
            endcase
    end

endmodule