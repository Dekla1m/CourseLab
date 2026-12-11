`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 01.12.2026 16:18:25
// Design Name: 
// Module Name: CPU_TOP
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


`timescale 1ns / 1ps

module CPU_TOP #(
    parameter PROG_INIT_FILE = "prog.mem"
)(
    input clk,
    input rst,

    // Управление выполнением и записью программы
    input cpu_en,
    input [9:0] prog_pc,
    input [31:0] prog_data,
    input prog_cmd_ready,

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

    wire [15:0] mem_addr_r;
    wire [15:0] mem_addr_w;
    wire [15:0] mem_data_w;
    wire [15:0] mem_data_r;
    wire mem_re;
    wire mem_we;


    // Процессор с внутренней памятью программы
    CPU #(
        .PROG_INIT_FILE(PROG_INIT_FILE)
    ) CORE (
        .clk(clk),
        .rst_inp(rst),

        .prog_pc(prog_pc),
        .prog_data(prog_data),
        .cpu_en(cpu_en),
        .prog_cmd_ready(prog_cmd_ready),

        .mem_addr_r(mem_addr_r),
        .mem_addr_w(mem_addr_w),
        .mem_data_w(mem_data_w),
        .mem_data_r(mem_data_r),
        .mem_re(mem_re),
        .mem_we(mem_we),

        .need()
    );


    // Память данных и регистры периферии
    cpu_data_subsystem DATA_SUBSYSTEM (
        .clk(clk),
        .rst(rst),

        .mem_addr_r(mem_addr_r),
        .mem_addr_w(mem_addr_w),
        .mem_data_w(mem_data_w),
        .mem_re(mem_re),
        .mem_we(mem_we),
        .mem_data_r(mem_data_r),

        .status_in(status_in),
        .errors_in(errors_in),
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
