`timescale 1ns / 1ps

module data_address_decode(
    input clk,
    input rst,

    // Интерфейс процессора
    input [15:0] mem_addr_r,
    input [15:0] mem_addr_w,
    input [15:0] mem_data_w,
    input mem_re,
    input mem_we,
    output reg [15:0] mem_data_r,

    // Интерфейс памяти данных
    output [9:0] ram_addr_r,
    output [9:0] ram_addr_w,
    output [15:0] ram_data_w,
    input [15:0] ram_data_r,
    output ram_re,
    output ram_we,

    // Интерфейс регистров периферии
    output [15:0] mmio_addr_r,
    output [15:0] mmio_addr_w,
    output [15:0] mmio_data_w,
    input [15:0] mmio_data_r,
    output mmio_re,
    output mmio_we,

    // Ошибка обращения за пределы выделенных областей
    output addr_error
);

    localparam [1:0] READ_NONE = 2'd0;
    localparam [1:0] READ_RAM  = 2'd1;
    localparam [1:0] READ_MMIO = 2'd2;

    wire select_ram_r;
    wire select_ram_w;
    wire select_mmio_r;
    wire select_mmio_w;

    reg [1:0] read_source;


    // RAM: 0000-03FF, MMIO: 8000-FFFF
    assign select_ram_r = (mem_addr_r[15:10] == 6'd0);
    assign select_ram_w = (mem_addr_w[15:10] == 6'd0);

    assign select_mmio_r = mem_addr_r[15];
    assign select_mmio_w = mem_addr_w[15];


    // Старшие биты участвуют в выборе RAM
    // Младшие 10 бит задают адрес слова внутри выбранной BRAM
    assign ram_addr_r = mem_addr_r[9:0];
    assign ram_addr_w = mem_addr_w[9:0];
    assign ram_data_w = mem_data_w;

    assign ram_re = !rst && mem_re && select_ram_r;
    assign ram_we = !rst && mem_we && select_ram_w;


    // Подключение MMIO
    assign mmio_addr_r = mem_addr_r;
    assign mmio_addr_w = mem_addr_w;
    assign mmio_data_w = mem_data_w;

    assign mmio_re = !rst && mem_re && select_mmio_r;
    assign mmio_we = !rst && mem_we && select_mmio_w;


    always @(posedge clk) // Выбор источника ответа
        if (rst)
            read_source <= READ_NONE;
        else if (mem_re) begin
            if (select_ram_r)
                read_source <= READ_RAM;
            else if (select_mmio_r)
                read_source <= READ_MMIO;
            else
                read_source <= READ_NONE;
        end

    always @(*) // Комбинационный возврат данных 
        case (read_source)
            READ_RAM:  mem_data_r = ram_data_r;
            READ_MMIO: mem_data_r = mmio_data_r;
            default:   mem_data_r = 16'd0;
        endcase

    assign addr_error =     // Ошибка адресации
        !rst && (
            (mem_re && !select_ram_r && !select_mmio_r) ||
            (mem_we && !select_ram_w && !select_mmio_w)
        );

endmodule