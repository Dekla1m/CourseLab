`timescale 1ns / 1ps

module system_TOP #(
    parameter BAUDRATE = 115200,
    parameter PROG_INIT_FILE = "prog.mem",
    parameter PROGRAM_PRELOADED = 1'b1,
    parameter BUTTON_DIV = 50000,
    parameter BUTTON_FILTER_WIDTH = 4,
    parameter RX_DEPTH = 256,
    parameter CPU_TX_DEPTH = 64,
    parameter TX_DEPTH = 128,
    parameter RESULT_DEPTH = 64
)(
    input CLK,
    input SYS_NRST,
    input UART_RXD,
    output UART_TXD,
    input BTN_PROG,
    input BTN_MODE
);

    wire clk_sys;
    wire clk_core;
    wire pll_locked;
    wire reset_request;
    wire work_reset_request;
    wire rst_hw;
    wire rst_work;
    (* max_fanout = 128 *) reg rst_core;
    wire work_rst_req;
    (* ASYNC_REG = "TRUE" *) reg [1:0] hw_reset_sync;
    (* ASYNC_REG = "TRUE" *) reg [1:0] work_reset_sync;
    (* ASYNC_REG = "TRUE" *) reg [1:0] core_reset_sync;

    wire button_ce;
    wire prog_button;
    wire mode_button;
    reg requested_mode;

    wire [9:0] uart_rx_data;
    wire uart_rx_valid;
    wire uart_tx_ready;
    wire [9:0] rx_data;
    wire rx_valid;
    wire rx_ready;
    wire rx_full;

    wire prog_rx_valid;
    wire key_rx_valid;
    wire data_rx_valid;
    wire prog_rx_ready;
    wire key_rx_ready;
    wire data_rx_ready;
    wire prog_en;
    wire key_en;
    wire data_en;
    wire program_loaded;
    wire program_mode;
    wire cpu_en;
    wire program_finish;
    wire [9:0] prog_pc;
    wire [31:0] prog_data;
    wire prog_write;
    wire [7:0] prog_tx_data;
    wire prog_tx_valid;
    wire prog_tx_ready;
    wire prog_tx_select;

    wire [2:0] control;
    wire [1:0] rx_route;
    wire tx_owner;
    wire [8:0] status;
    wire [8:0] errors;
    wire [2:0] events;
    wire fault;

    wire [7:0] cpu_tx_data;
    wire cpu_tx_write;
    wire cpu_tx_full;
    wire [7:0] cpu_tx_head;
    wire cpu_tx_valid;
    wire cpu_tx_ready;
    wire cpu_tx_active;

    wire [255:0] cpu_key;
    wire cpu_key_valid;
    wire cpu_key_ready;
    wire [127:0] cpu_block;
    wire cpu_block_valid;
    wire cpu_block_ready;
    wire [127:0] cpu_result;
    wire cpu_result_valid;
    wire cpu_result_ready;

    wire [255:0] key;
    wire key_valid;
    wire key_noerr;
    wire key_accept;
    wire key_adapter_ready;

    wire [127:0] enc_packet;
    wire enc_packet_valid;
    wire enc_packet_noerr;
    wire enc_packet_last;
    wire enc_rx_ready;
    wire [127:0] dec_packet;
    wire dec_packet_valid;
    wire dec_packet_noerr;
    wire dec_packet_last;
    wire dec_rx_ready;
    wire [127:0] packet;
    wire packet_valid;
    wire packet_noerr;
    wire packet_last;
    wire packet_accept;
    wire block_adapter_ready;

    wire [127:0] result;
    wire result_valid;
    wire result_last;
    wire result_ready;
    wire key_applied;
    wire data_accepted;
    wire adapter_busy;
    wire keys_ready;
    wire mode_dec;
    wire work_pending;
    wire adapter_overflow;

    wire [7:0] out_data;
    wire out_valid;
    wire out_last;
    wire out_ready;
    wire [7:0] tx_data;
    wire tx_valid;
    wire tx_last;
    wire tx_full;
    wire [8:0] tx_head;
    wire tx_head_valid;
    wire uart_done;

    clk_wiz_0 CLOCKS (
        .clk_in1(CLK), .reset(!SYS_NRST), .locked(pll_locked),
        .clk_out1(clk_core), .clk_out2(clk_sys)
    );

    assign reset_request = !SYS_NRST || !pll_locked;
    assign work_reset_request = reset_request || work_rst_req;
    assign rst_hw = hw_reset_sync[1];
    assign rst_work = work_reset_sync[1];
    
    // Допускаем сброс на следующем такте
    always @(posedge clk_core)
        rst_core <= core_reset_sync[1];

    // Установка сбросов от программатора
    always @(posedge clk_sys)
        if (reset_request) hw_reset_sync <= 2'b11;
        else hw_reset_sync <= {hw_reset_sync[0], 1'b0};

    always @(posedge clk_sys)
        if (work_reset_request) work_reset_sync <= 2'b11;
        else work_reset_sync <= {work_reset_sync[0], 1'b0};

    always @(posedge clk_core)
        if (work_reset_request) core_reset_sync <= 2'b11;
        else core_reset_sync <= {core_reset_sync[0], 1'b0};

    KM_CLK_DIVIDER #(.count_divide(BUTTON_DIV)) BUTTON_CLOCK (
        .clk(clk_sys), .rst(rst_hw), .out_clk(button_ce)
    );
    KM_FILTER_DREB #(.CNTR_WIDTH(BUTTON_FILTER_WIDTH)) PROG_BUTTON (
        .CLK(clk_sys), .CE(button_ce), .BTN_IN(BTN_PROG), .RST(rst_hw),
        .BTN_OUT(), .BTN_CEO(prog_button)
    );
    KM_FILTER_DREB #(.CNTR_WIDTH(BUTTON_FILTER_WIDTH)) MODE_BUTTON (
        .CLK(clk_sys), .CE(button_ce), .BTN_IN(BTN_MODE), .RST(rst_hw),
        .BTN_OUT(), .BTN_CEO(mode_button)
    );
    always @(posedge clk_sys)
        if (rst_work) requested_mode <= 1'b0;
        else if (mode_button) requested_mode <= !requested_mode;

    UART_TOP #(.FREQ(100000000), .BAUDRATE(BAUDRATE), .RATIO(8)) UART (
        .clk(clk_sys), .rst(rst_work), .RXD(UART_RXD), .TXD(UART_TXD),
        .TX_VALID(uart_rx_valid), .TX_DATA(uart_rx_data),
        .RX_VALID(tx_head_valid), .RX_DATA(tx_head[7:0]), .RX_READY(uart_tx_ready)
    );
    FIFO #(.WORD_SIZE(10), .FIFO_DEPTH(RX_DEPTH)) RX_FIFO (
        .reset(rst_work), .clk_in_write(clk_sys), .data_in(uart_rx_data),
        .write_enable(uart_rx_valid), .full(rx_full), .clk_in_read(clk_sys),
        .read_ready(rx_ready), .data_out(rx_data), .read_valid(rx_valid), .empty()
    );

    router_btw_prog_cpu #(.PROGRAM_PRELOADED(PROGRAM_PRELOADED)) ROUTER (
        .clk(clk_sys), .rst(rst_hw), .btn_pulse(prog_button), .finish(program_finish),
        .work_enable(control[0]), .rx_route(rx_route), .fault(fault),
        .key_done(key_valid && key_accept), .data_done(packet_valid && packet_last && packet_accept),
        .rx_valid(rx_valid), .rx_ready(rx_ready), .prog_rx_ready(prog_rx_ready),
        .key_rx_ready(key_rx_ready), .data_rx_ready(data_rx_ready),
        .prog_rx_valid(prog_rx_valid), .key_rx_valid(key_rx_valid), .data_rx_valid(data_rx_valid),
        .prog_en(prog_en), .key_en(key_en), .data_en(data_en), .program_loaded(program_loaded),
        .TX_VALID(prog_tx_valid), .TX_DATA(prog_tx_data), .TX_READY(prog_tx_ready),
        .mode(program_mode), .tx_select(prog_tx_select)
    );
    CPU_prog PROGRAMMER (
        .clk(clk_sys), .rst(rst_hw), .TX_DATA(rx_data), .TX_VALID(prog_rx_valid),
        .prog_en(prog_en), .prog_pc(prog_pc), .prog_data(prog_data),
        .prog_cmd_ready(prog_write), .finish(program_finish),
        .work_rst_req(work_rst_req), .TX_READY(prog_rx_ready)
    );

    assign cpu_en = program_loaded && !program_mode;
    assign status = {work_pending, cpu_tx_active, mode_dec, 4'd0, keys_ready, adapter_busy};
    assign errors = {3'd0, adapter_overflow, (packet_valid && !packet_noerr),
                     (key_valid && !key_noerr), (uart_rx_valid && rx_full),
                     (uart_rx_valid && uart_rx_data[9]), (uart_rx_valid && uart_rx_data[8])};
    assign events = {uart_done, data_accepted, key_applied};

    CPU_TOP #(.PROG_INIT_FILE(PROG_INIT_FILE)) PROCESSOR (
        .clk(clk_sys), .rst(rst_work), .cpu_en(cpu_en), .prog_pc(prog_pc),
        .prog_data(prog_data), .prog_cmd_ready(prog_write),
        .status_in(status), .errors_in(errors), .events_in(events), .fault(fault),
        .button_mode(requested_mode), .cpu_tx_full(cpu_tx_full),
        .cpu_tx_data(cpu_tx_data), .cpu_tx_we(cpu_tx_write),
        .key_ready(cpu_key_ready), .key_data(cpu_key), .key_valid(cpu_key_valid),
        .block_ready(cpu_block_ready), .block_data(cpu_block), .block_valid(cpu_block_valid),
        .result_data(cpu_result), .result_valid(cpu_result_valid), .result_ready(cpu_result_ready),
        .control(control), .rx_route(rx_route), .tx_owner(tx_owner)
    );

    Key_input_order KEY_INPUT (
        .clk(clk_sys), .rst(rst_work), .mode(1'b0), .TX_DATA(rx_data),
        .TX_VALID(key_rx_valid), .TX_READY(key_rx_ready), .key_ready_receiver(key_accept),
        .key(key), .key_valid(key_valid), .key_noerr(key_noerr)
    );
    Data_input_order ENC_INPUT (
        .clk(clk_sys), .rst(rst_work), .TX_DATA(rx_data),
        .TX_VALID(data_rx_valid && !mode_dec), .TX_READY(enc_rx_ready),
        .packet_accept(packet_accept && !mode_dec), .packet(enc_packet),
        .packet_valid(enc_packet_valid), .packet_noerr(enc_packet_noerr), .packet_last(enc_packet_last)
    );
    Data_input_order_dec DEC_INPUT (
        .clk(clk_sys), .rst(rst_work), .TX_DATA(rx_data),
        .TX_VALID(data_rx_valid && mode_dec), .TX_READY(dec_rx_ready),
        .packet_accept(packet_accept && mode_dec), .packet(dec_packet),
        .packet_valid(dec_packet_valid), .packet_noerr(dec_packet_noerr), .packet_last(dec_packet_last)
    );

    assign data_rx_ready = mode_dec ? dec_rx_ready : enc_rx_ready;
    assign packet = mode_dec ? dec_packet : enc_packet;
    assign packet_valid = mode_dec ? dec_packet_valid : enc_packet_valid;
    assign packet_noerr = mode_dec ? dec_packet_noerr : enc_packet_noerr;
    assign packet_last = mode_dec ? dec_packet_last : enc_packet_last;
    // Ошибочный кандидат освобождает формирователь, но не попадает в ускоритель.
    assign key_accept = !key_noerr || key_adapter_ready;
    assign packet_accept = !packet_noerr || block_adapter_ready;

    accelerator_adapter #(.RESULT_DEPTH(RESULT_DEPTH)) ACCELERATOR (
        .clk_sys(clk_sys), .clk_core(clk_core), .rst_sys(rst_work), .rst_core(rst_core),
        .fault(fault), .control(control), .uart_done(uart_done),
        .cpu_key(cpu_key), .cpu_key_valid(cpu_key_valid), .cpu_key_ready(cpu_key_ready),
        .cpu_block(cpu_block), .cpu_block_valid(cpu_block_valid), .cpu_block_ready(cpu_block_ready),
        .cpu_result(cpu_result), .cpu_result_valid(cpu_result_valid), .cpu_result_ready(cpu_result_ready),
        .work_key(key), .work_key_valid(key_valid && key_noerr), .work_key_ready(key_adapter_ready),
        .work_block(packet), .work_block_valid(packet_valid && packet_noerr),
        .work_block_last(packet_last), .work_block_ready(block_adapter_ready),
        .work_result(result), .work_result_valid(result_valid), .work_result_last(result_last),
        .work_result_ready(result_ready), .key_applied(key_applied), .data_accepted(data_accepted),
        .busy(adapter_busy), .keys_ready(keys_ready), .mode_dec(mode_dec),
        .work_pending(work_pending), .overflow(adapter_overflow)
    );

    Create_output_order OUTPUT_ORDER (
        .clk(clk_sys), .rst(rst_work), .packet(result), .packet_valid(result_valid),
        .packet_last(result_last), .packet_ready(result_ready),
        .out_data(out_data), .out_valid(out_valid), .out_last(out_last), .out_ready(out_ready)
    );
    FIFO #(.WORD_SIZE(8), .FIFO_DEPTH(CPU_TX_DEPTH)) CPU_TX_FIFO (
        .reset(rst_work), .clk_in_write(clk_sys), .data_in(cpu_tx_data),
        .write_enable(cpu_tx_write), .full(cpu_tx_full), .clk_in_read(clk_sys),
        .read_ready(cpu_tx_ready), .data_out(cpu_tx_head), .read_valid(cpu_tx_valid), .empty()
    );
    TX_selector #(.CPU_FIFO_DEPTH(CPU_TX_DEPTH)) TX_SELECT (
        .clk(clk_sys), .rst(rst_work), .fault(fault), .tx_select(prog_tx_select),
        .prog_data(prog_tx_data), .prog_valid(prog_tx_valid), .prog_ready(prog_tx_ready),
        .cpu_select(tx_owner), .cpu_write(cpu_tx_write), .cpu_data(cpu_tx_head),
        .cpu_valid(cpu_tx_valid), .cpu_ready(cpu_tx_ready), .cpu_active(cpu_tx_active),
        .kuz_data(out_data), .kuz_valid(out_valid), .kuz_last(out_last), .kuz_ready(out_ready),
        .TX_DATA(tx_data), .TX_VALID(tx_valid), .TX_LAST(tx_last), .TX_READY(!tx_full)
    );
    FIFO #(.WORD_SIZE(9), .FIFO_DEPTH(TX_DEPTH)) TX_FIFO (
        .reset(rst_work), .clk_in_write(clk_sys), .data_in({tx_last, tx_data}),
        .write_enable(tx_valid), .full(tx_full), .clk_in_read(clk_sys),
        .read_ready(uart_tx_ready), .data_out(tx_head), .read_valid(tx_head_valid), .empty()
    );
    uart_message_done UART_DONE (
        .clk(clk_sys), .rst(rst_work), .byte_accept(tx_head_valid && uart_tx_ready),
        .byte_last(tx_head[8]), .uart_ready(uart_tx_ready), .message_done(uart_done)
    );

endmodule
