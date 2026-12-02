`timescale 1ns / 1ps

// DEC: целые блоки ASCII HEX, конец сообщени€ CRLF, без дополнени€.
module Data_input_order_dec(
    input clk,
    input rst,
    input [9:0] TX_DATA,
    input TX_VALID,
    output TX_READY,
    input packet_accept,
    output reg [127:0] packet,
    output reg packet_valid,
    output reg packet_noerr,
    output reg packet_last
);

    localparam READ = 0;
    localparam WAIT_LF = 1;
    localparam OUTPUT = 2;

    reg [1:0] state;
    reg [127:0] buffer;
    reg [5:0] digits;
    reg message_ok;
    reg [3:0] held_digit;
    reg held_ok;
    reg continuation;
    wire [3:0] digit;
    wire digit_valid;
    wire byte_ok;

    KM_ASCII_TO_HEX CONVERTER (
        .ASCII(TX_DATA[7:0]), .HEX(digit), .HEX_FLAG(digit_valid)
    );

    assign byte_ok = !(|TX_DATA[9:8]);
    assign TX_READY = !rst && (state != OUTPUT);

    // ѕолный блок удерживаетс€ до следующего символа: CRLF делает его последним,
    // перва€ цифра следующего блока сохран€етс€ до подтверждени€ предыдущего.
    always @(posedge clk)
        if (rst) begin
            state <= READ;
            buffer <= 128'd0;
            digits <= 6'd0;
            message_ok <= 1'b1;
            held_digit <= 4'd0;
            held_ok <= 1'b0;
            continuation <= 1'b0;
            packet <= 128'd0;
            packet_valid <= 1'b0;
            packet_noerr <= 1'b0;
            packet_last <= 1'b0;
        end
        else
            case (state)
                READ: begin
                    if (TX_VALID && TX_READY) begin
                        if (TX_DATA[7:0] == 8'h0D) begin
                            message_ok <= message_ok && byte_ok && (digits == 32);
                            state <= WAIT_LF;
                        end
                        else if (digits == 32) begin
                            packet <= buffer;
                            packet_valid <= 1'b1;
                            packet_noerr <= message_ok;
                            packet_last <= 1'b0;
                            held_digit <= digit;
                            held_ok <= byte_ok && digit_valid;
                            continuation <= 1'b1;
                            state <= OUTPUT;
                        end
                        else begin
                            buffer <= {buffer[123:0], digit};
                            digits <= digits + 6'd1;
                            message_ok <= message_ok && byte_ok && digit_valid;
                        end
                    end
                end

                WAIT_LF: begin
                    if (TX_VALID && TX_READY) begin
                        if (TX_DATA[7:0] == 8'h0A) begin
                            packet <= buffer;
                            packet_valid <= 1'b1;
                            packet_noerr <= message_ok && byte_ok;
                            packet_last <= 1'b1;
                            continuation <= 1'b0;
                            state <= OUTPUT;
                        end
                        else
                            message_ok <= 1'b0;
                    end
                end

                OUTPUT: begin
                    if (packet_valid && packet_accept) begin
                        packet_valid <= 1'b0;
                        state <= READ;
                        if (continuation) begin
                            buffer <= {124'd0, held_digit};
                            digits <= 6'd1;
                            message_ok <= message_ok && held_ok;
                        end
                        else begin
                            buffer <= 128'd0;
                            digits <= 6'd0;
                            message_ok <= 1'b1;
                        end
                    end
                end

                default:
                    state <= READ;
            endcase

endmodule
