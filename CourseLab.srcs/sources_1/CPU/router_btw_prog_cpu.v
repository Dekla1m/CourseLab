`timescale 1ns / 1ps

module router_btw_prog_cpu #(
    parameter PROGRAM_PRELOADED = 1'b1
)(
    input clk,
    input rst,
    input btn_pulse,
    input finish,

    // Управление рабочим вводом, все сигналы относятся к clk
    input work_enable,
    input [1:0] rx_route,
    input fault,
    input key_done,
    input data_done,

    input rx_valid,
    output rx_ready,
    input prog_rx_ready,
    input key_rx_ready,
    input data_rx_ready,
    output prog_rx_valid,
    output key_rx_valid,
    output data_rx_valid,
    output reg prog_en,
    output reg key_en,
    output reg data_en,
    output reg program_loaded,

    output reg TX_VALID,
    output reg [7:0] TX_DATA,
    input TX_READY,

    output reg mode,
    output reg tx_select
);

    localparam [2:0] CPU_RUN     = 3'd0;
    localparam [2:0] WAIT_FINISH = 3'd1;
    localparam [2:0] TX_REQUEST  = 3'd2;
    localparam [2:0] TX_SEND     = 3'd3;

    localparam [2:0] START_REQUEST = 3'd4;
    localparam [2:0] START_SEND = 3'd5;

    localparam [2:0] PROG_START = 3'd6;
    localparam [2:0] PROG_RESET = 3'd7;

    localparam [1:0] RX_NONE = 2'd0;
    localparam [1:0] RX_KEY = 2'd1;
    localparam [1:0] RX_DATA = 2'd2;

    reg [2:0] state;
    reg [1:0] rx_owner;
    reg work_closed_seen;
    reg route_wait;
    reg [3:0] cnt;

    reg [7:0] out_sentence [0:15];
    reg [7:0] start_sentence [0:14];

    initial begin
        out_sentence[0]  = "p";
        out_sentence[1]  = "r";
        out_sentence[2]  = "o";
        out_sentence[3]  = "g";
        out_sentence[4]  = "r";
        out_sentence[5]  = "a";
        out_sentence[6]  = "m";
        out_sentence[7]  = " ";
        out_sentence[8]  = "f";
        out_sentence[9]  = "i";
        out_sentence[10] = "n";
        out_sentence[11] = "i";
        out_sentence[12] = "s";
        out_sentence[13] = "h";
        out_sentence[14] = 8'h0D;
        out_sentence[15] = 8'h0A;

        start_sentence[0] = "p";
        start_sentence[1] = "r";
        start_sentence[2] = "o";
        start_sentence[3] = "g";
        start_sentence[4] = "r";
        start_sentence[5] = "a";
        start_sentence[6] = "m";
        start_sentence[7] = " ";
        start_sentence[8] = "s";
        start_sentence[9] = "t";
        start_sentence[10] = "a";
        start_sentence[11] = "r";
        start_sentence[12] = "t";
        start_sentence[13] = 8'h0D;
        start_sentence[14] = 8'h0A;
    end

    // Данные RX FIFO подключаются к трём получателям снаружи модуля.
    // prog_en запускает сброс заранее; байты открываются только после уведомления.
    assign prog_rx_valid = rx_valid && prog_en && (state == WAIT_FINISH);
    assign key_rx_valid = rx_valid && key_en;
    assign data_rx_valid = rx_valid && data_en;

    assign rx_ready =
        ((state == WAIT_FINISH) && prog_en && prog_rx_ready) ||
        (key_en && key_rx_ready) ||
        (data_en && data_rx_ready);

    // Маршрут сохраняется от первого байта до подтверждения результата формирователя.
    always @(posedge clk)
        if (rst)
            rx_owner <= RX_NONE;
        else if (state != CPU_RUN || fault || btn_pulse)
            rx_owner <= RX_NONE;
        else
            case (rx_owner)
                RX_NONE: begin
                    if (rx_valid && rx_ready) begin
                        if (key_en)
                            rx_owner <= RX_KEY;
                        else if (data_en)
                            rx_owner <= RX_DATA;
                    end
                end
                RX_KEY: if (key_done) rx_owner <= RX_NONE;
                RX_DATA: if (data_done) rx_owner <= RX_NONE;
                default: rx_owner <= RX_NONE;
            endcase

    // После загрузки старое разрешение MMIO не открывает ввод до инициализации новой программы.
    always @(posedge clk)
        if (rst)
            work_closed_seen <= 1'b0;
        else if (state != CPU_RUN)
            work_closed_seen <= 1'b0;
        else if (!work_enable)
            work_closed_seen <= 1'b1;

    // После завершения кадра старый маршрут закрыт до PAUSE от CPU.
    // PAUSE внутри ещё принимаемого кадра не отменяет ожидание после его конца.
    always @(posedge clk)
        if (rst || (state != CPU_RUN) || fault || btn_pulse)
            route_wait <= 1'b0;
        else if (((rx_owner == RX_KEY) && key_done) ||
                 ((rx_owner == RX_DATA) && data_done))
            route_wait <= 1'b1;
        else if (rx_route == RX_NONE)
            route_wait <= 1'b0;

    always @(posedge clk)
        if (rst) begin
            state <= CPU_RUN;
            cnt <= 4'd0;
            program_loaded <= PROGRAM_PRELOADED;
        end
        else
            case (state)
                CPU_RUN: begin
                    cnt <= 4'd0;

                    // Кнопка отменяет текущий кадр, в том числе при старом fault.
                    if (btn_pulse) begin
                        state <= PROG_START;
                        program_loaded <= 1'b0;
                    end
                end

                WAIT_FINISH: begin
                    if (finish && !fault) begin
                        program_loaded <= 1'b1;
                        state <= TX_REQUEST;
                        cnt <= 4'd0;
                    end
                end

                TX_REQUEST: begin
                    state <= TX_SEND;
                end

                TX_SEND: begin
                    if (TX_VALID && TX_READY) begin
                        if (cnt == 4'd15) begin
                            state <= CPU_RUN;
                            cnt <= 4'd0;
                        end
                        else
                            cnt <= cnt + 4'd1;
                    end
                end

                // На первом фронте CPU_prog видит prog_en и поднимает work_rst_req.
                PROG_START: begin
                    state <= PROG_RESET;
                end

                // На следующем фронте импульс снят; можно запрашивать TX уведомления.
                PROG_RESET: begin
                    state <= START_REQUEST;
                end

                START_REQUEST: begin
                    state <= START_SEND;
                end

                START_SEND: begin
                    if (TX_VALID && TX_READY) begin
                        if (cnt == 4'd14) begin
                            cnt <= 4'd0;
                            state <= WAIT_FINISH;
                        end
                        else
                            cnt <= cnt + 4'd1;
                    end
                end

                default: begin
                    state <= CPU_RUN;
                    cnt <= 4'd0;
                end
            endcase


    always @(*) begin
        mode = 1'b0;
        tx_select = 1'b0;
        TX_VALID = 1'b0;
        TX_DATA = 8'd0;
        prog_en = 1'b0;
        key_en = 1'b0;
        data_en = 1'b0;

        if (!rst)
            case (state)
                CPU_RUN: begin
                    if (program_loaded && !fault && !btn_pulse) begin
                        if (rx_owner == RX_KEY)
                            key_en = 1'b1;
                        else if (rx_owner == RX_DATA)
                            data_en = 1'b1;
                        else if (work_enable && work_closed_seen &&
                                 !route_wait) begin
                            if (rx_route == RX_KEY)
                                key_en = 1'b1;
                            else if (rx_route == RX_DATA)
                                data_en = 1'b1;
                        end
                    end
                end

                WAIT_FINISH: begin
                    prog_en = !fault;
                    mode = 1'b1;
                end

                TX_REQUEST: begin
                    mode = 1'b1;
                    tx_select = 1'b1;
                end

                TX_SEND: begin
                    mode = 1'b1;
                    tx_select = 1'b1;
                    TX_VALID = 1'b1;
                    TX_DATA = out_sentence[cnt];
                end

                PROG_START, PROG_RESET: begin
                    mode = 1'b1;
                    prog_en = 1'b1;
                end

                START_REQUEST: begin
                    mode = 1'b1;
                    prog_en = 1'b1;
                    tx_select = 1'b1;
                end

                START_SEND: begin
                    mode = 1'b1;
                    prog_en = 1'b1;
                    tx_select = 1'b1;
                    TX_VALID = 1'b1;
                    TX_DATA = start_sentence[cnt];
                end

                default: begin
                    mode = 1'b0;
                    tx_select = 1'b0;
                    TX_VALID = 1'b0;
                    TX_DATA = 8'd0;
                end
            endcase
    end

endmodule