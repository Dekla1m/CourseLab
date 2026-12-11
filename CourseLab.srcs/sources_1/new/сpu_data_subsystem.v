`timescale 1ns / 1ps

module cpu_data_subsystem(
    input clk,
    input rst,

    // Интерфейс процессора
    input [15:0] mem_addr_r,
    input [15:0] mem_addr_w,
    input [15:0] mem_data_w,
    input mem_re,
    input mem_we,
    output [15:0] mem_data_r,

    // Состояния аппаратуры в тактовом домене clk
    input [8:0] status_in,
    input [8:0] errors_in,
    input [2:0] events_in,
    output fault,
    input button_mode,
    input button_key,

    // Интерфейс записи в FIFO сообщений CPU
    input cpu_tx_full,
    output [7:0] cpu_tx_data,
    output cpu_tx_we,

    // Байт из RX FIFO, выбранный роутером для CPU.
    input [9:0] cpu_rx_data,
    input cpu_rx_valid,
    output cpu_rx_ready,

    // Передача ключа адаптеру ускорителя
    input key_ready,
    output [255:0] key_data,
    output key_valid,

    // Передача блока адаптеру ускорителя
    input block_ready,
    output [127:0] block_data,
    output block_valid,

    // Приём результата от адаптера ускорителя
    input [127:0] result_data,
    input result_valid,
    output result_ready,

    // Сохранённые запросы управления аппаратурой
    output [2:0] control,
    output [1:0] rx_route,
    output tx_owner
);

    localparam [8:0] ERROR_ADDRESS = 9'h080;

    wire [9:0] ram_addr_r;
    wire [9:0] ram_addr_w;
    wire [15:0] ram_data_w;
    wire [15:0] ram_data_r;
    wire ram_re;
    wire ram_we;

    wire [15:0] mmio_addr_r;
    wire [15:0] mmio_addr_w;
    wire [15:0] mmio_data_w;
    wire [15:0] mmio_data_r;
    wire mmio_re;
    wire mmio_we;

    wire addr_error;
    wire [8:0] mmio_errors;


    // Объединение внешних ошибок и ошибки адресного декодера
    // Ошибка декодера поступает в MMIO даже тогда,
    // когда само обращение не попало в область MMIO.
    assign mmio_errors =
        errors_in | (addr_error ? ERROR_ADDRESS : 9'd0);


    // Выбор получателя обращения и источника ответа чтения
    data_address_decode ADDRESS_DECODE (
        .clk(clk),
        .rst(rst),

        .mem_addr_r(mem_addr_r),
        .mem_addr_w(mem_addr_w),
        .mem_data_w(mem_data_w),
        .mem_re(mem_re),
        .mem_we(mem_we),
        .mem_data_r(mem_data_r),

        .ram_addr_r(ram_addr_r),
        .ram_addr_w(ram_addr_w),
        .ram_data_w(ram_data_w),
        .ram_data_r(ram_data_r),
        .ram_re(ram_re),
        .ram_we(ram_we),

        .mmio_addr_r(mmio_addr_r),
        .mmio_addr_w(mmio_addr_w),
        .mmio_data_w(mmio_data_w),
        .mmio_data_r(mmio_data_r),
        .mmio_re(mmio_re),
        .mmio_we(mmio_we),

        .addr_error(addr_error)
    );


    // Память данных процессора
    BRAM #(
        .RAM_W(16),
        .RAM_D(1024)
    ) MEM (
        .clk(clk),
        .addra(ram_addr_w),
        .addrb(ram_addr_r),
        .dina(ram_data_w),
        .wea(ram_we),
        .enb(ram_re),
        .doutb(ram_data_r)
    );


    // Регистры управления, состояний и обмена с аппаратурой
    mmio_regs MMIO (
        .clk(clk),
        .rst(rst),

        .mmio_addr_r(mmio_addr_r),
        .mmio_addr_w(mmio_addr_w),
        .mmio_data_w(mmio_data_w),
        .mmio_re(mmio_re),
        .mmio_we(mmio_we),
        .mmio_data_r(mmio_data_r),

        .status_in(status_in),
        .errors_in(mmio_errors),
        .events_in(events_in),
        .fault(fault),
        .button_mode(button_mode),
        .button_key(button_key),

        .cpu_tx_full(cpu_tx_full),
        .cpu_tx_data(cpu_tx_data),
        .cpu_tx_we(cpu_tx_we),

        .cpu_rx_data(cpu_rx_data),
        .cpu_rx_valid(cpu_rx_valid),
        .cpu_rx_ready(cpu_rx_ready),

        .key_ready(key_ready),
        .key_data(key_data),
        .key_valid(key_valid),

        .block_ready(block_ready),
        .block_data(block_data),
        .block_valid(block_valid),

        .result_data(result_data),
        .result_valid(result_valid),
        .result_ready(result_ready),

        .control(control),
        .rx_route(rx_route),
        .tx_owner(tx_owner)
    );

endmodule
