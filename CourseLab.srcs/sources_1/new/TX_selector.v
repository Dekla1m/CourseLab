`timescale 1ns / 1ps

module TX_selector #(
    parameter CPU_FIFO_DEPTH = 64
)(
    input clk,
    input rst,
    input fault,

    // Уведомление программатора
    input tx_select,
    input [7:0] prog_data,
    input prog_valid,
    output reg prog_ready,

    // FIFO сообщений CPU
    input cpu_select,
    input cpu_write,
    input [7:0] cpu_data,
    input cpu_valid,
    output reg cpu_ready,
    output cpu_active,

    // Выходной формирователь Кузнечика
    input [7:0] kuz_data,
    input kuz_valid,
    input kuz_last,
    output reg kuz_ready,

    // Общий выход в TX FIFO или UART
    output reg [7:0] TX_DATA,
    output reg TX_VALID,
    output reg TX_LAST,
    input TX_READY
);

    localparam [1:0] IDLE      = 2'd0;
    localparam [1:0] SEND_PROG = 2'd1;
    localparam [1:0] SEND_CPU  = 2'd2;
    localparam [1:0] SEND_KUZ  = 2'd3;

    localparam CPU_COUNT_W = $clog2(CPU_FIFO_DEPTH + 1);

    reg [1:0] state;
    reg [CPU_COUNT_W-1:0] cpu_pending;

    wire cpu_take;

    assign cpu_take = cpu_valid && cpu_ready;
    assign cpu_active = !rst && (state == SEND_CPU);


    // Число байтов, записанных в FIFO CPU, но ещё не переданных дальше
    // cpu_write подключается к cpu_tx_we из MMIO
    // Обе стороны FIFO CPU здесь работают от одного clk
    always @(posedge clk)
        if (rst)
            cpu_pending <= {CPU_COUNT_W{1'b0}};
        else if (cpu_write && !cpu_take)
            cpu_pending <= cpu_pending + 1'b1;
        else if (!cpu_write && cpu_take)
            cpu_pending <= cpu_pending - 1'b1;


    // Выбор источника на границе сообщения
    always @(posedge clk)
        if (rst)
            state <= IDLE;
        else
            case (state)
                IDLE: begin
                    if (tx_select)
                        state <= SEND_PROG;
                    else if (cpu_select)
                        state <= SEND_CPU;
                    else if (kuz_valid && !fault)
                        state <= SEND_KUZ;
                end

                SEND_PROG: begin
                    // Роутер снимает запрос после принятия последней буквы
                    if (!tx_select && !prog_valid)
                        state <= IDLE;
                end

                SEND_CPU: begin
                    // Снятие cpu_select завершает сообщение после осушения FIFO
                    // Запрос программатора появляется при остановленном CPU
                    // оставшиеся байты старой программы сначала передаются дальше
                    if ((!cpu_select || tx_select) &&
                        (cpu_pending == 0) &&
                        !cpu_write)
                        state <= IDLE;
                end

                SEND_KUZ: begin
                    // При ошибке незавершённый ответ отменяется, CPU может вывести причину
                    if (fault || (kuz_valid && kuz_ready && kuz_last))
                        state <= IDLE;
                end

                default:
                    state <= IDLE;
            endcase


    // Готовность получает только выбранный источник
    always @(*) begin
        prog_ready = 1'b0;
        cpu_ready = 1'b0;
        kuz_ready = 1'b0;

        TX_DATA = 8'd0;
        TX_VALID = 1'b0;
        TX_LAST = 1'b0;

        if (!rst)
            case (state)
                SEND_PROG: begin
                    TX_DATA = prog_data;
                    TX_VALID = prog_valid;
                    prog_ready = TX_READY;
                end

                SEND_CPU: begin
                    TX_DATA = cpu_data;
                    TX_VALID = cpu_valid;
                    cpu_ready = TX_READY;
                end

                SEND_KUZ: begin
                    TX_DATA = kuz_data;
                    TX_VALID = kuz_valid;
                    TX_LAST = kuz_last;
                    kuz_ready = TX_READY;
                end

                default: begin
                    TX_DATA = 8'd0;
                    TX_VALID = 1'b0;
                end
            endcase
    end

endmodule