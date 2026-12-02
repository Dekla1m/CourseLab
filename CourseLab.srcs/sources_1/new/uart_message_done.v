`timescale 1ns / 1ps

module uart_message_done(
    input clk,
    input rst,
    input byte_accept,
    input byte_last,
    input uart_ready,
    output reg message_done
);

    localparam [1:0] IDLE = 2'd0;
    localparam [1:0] WAIT_BUSY = 2'd1;
    localparam [1:0] WAIT_READY = 2'd2;

    reg [1:0] state;

    // Метка берётся только на фронте приёма байта UART.
    // Первоначальная готовность не считается завершением: сначала ждём занятость.
    always @(posedge clk)
        if (rst) begin
            state <= IDLE;
            message_done <= 1'b0;
        end
        else begin
            message_done <= 1'b0;

            case (state)
                IDLE: begin
                    if (byte_accept && byte_last)
                        state <= WAIT_BUSY;
                end

                WAIT_BUSY: begin
                    if (!uart_ready)
                        state <= WAIT_READY;
                end

                WAIT_READY: begin
                    if (uart_ready) begin
                        message_done <= 1'b1;

                        // На этом же фронте UART может принять следующий помеченный байт.
                        if (byte_accept && byte_last)
                            state <= WAIT_BUSY;
                        else
                            state <= IDLE;
                    end
                end

                default:
                    state <= IDLE;
            endcase
        end

endmodule
