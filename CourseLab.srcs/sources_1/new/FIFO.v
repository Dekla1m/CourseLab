`timescale 1ns / 1ps

// Асинхронный FIFO с предварительной выборкой выходного слова.
// FIFO_DEPTH - степень двойки, не меньше 2.
//
// Запись: write_enable && !full.
// Чтение: read_valid && read_ready.
//
// Запрос reset захватывается асинхронно.
// Рабочие регистры и управление BRAM сбрасываются по своим clocks.
// Во время общего сброса источник и приёмник также должны быть остановлены.

module FIFO #(
    parameter WORD_SIZE = 8,
    parameter FIFO_DEPTH = 64
)(
    input reset,

    input clk_in_write,
    input [WORD_SIZE-1:0] data_in,
    input write_enable,
    output full,

    input clk_in_read,
    input read_ready,
    output reg [WORD_SIZE-1:0] data_out,
    output read_valid,
    output empty
);

    localparam ADDR_WIDTH = $clog2(FIFO_DEPTH);
    localparam PTR_WIDTH = ADDR_WIDTH + 1;

    localparam [PTR_WIDTH-1:0] FULL_MASK =
        (1 << ADDR_WIDTH) | (1 << (ADDR_WIDTH - 1));


    // Запрос сброса не теряется между фронтами clocks.
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [1:0] wr_reset_sync;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [1:0] rd_reset_sync;

    // Эти регистры не имеют асинхронного set/reset.
    // Только их выходы участвуют в рабочем управлении FIFO.
    (* max_fanout = 64 *) reg wr_reset;
    (* max_fanout = 64 *) reg rd_reset;


    (* ram_style = "block" *)
    reg [WORD_SIZE-1:0] mem [0:FIFO_DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_bin;
    reg [PTR_WIDTH-1:0] wr_gray;
    reg [PTR_WIDTH-1:0] rd_bin;
    reg [PTR_WIDTH-1:0] rd_gray;

    reg full_reg;
    reg read_valid_reg;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [PTR_WIDTH-1:0] rd_gray_w1;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [PTR_WIDTH-1:0] rd_gray_w2;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [PTR_WIDTH-1:0] wr_gray_r1;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [PTR_WIDTH-1:0] wr_gray_r2;

    wire wr_take;
    wire rd_take;

    wire [PTR_WIDTH-1:0] wr_bin_next;
    wire [PTR_WIDTH-1:0] rd_bin_next;
    wire [PTR_WIDTH-1:0] wr_gray_next;
    wire [PTR_WIDTH-1:0] rd_gray_next;

    wire next_head_available;
    wire head_available;
    wire following_head_available;
    wire [PTR_WIDTH-1:0] rd_bin_plus_one;
    wire [PTR_WIDTH-1:0] rd_gray_plus_one;


    // Асинхронное установление запроса, синхронное снятие.
    always @(posedge clk_in_write or posedge reset)
        if (reset)
            wr_reset_sync <= 2'b11;
        else
            wr_reset_sync <= {wr_reset_sync[0], 1'b0};

    always @(posedge clk_in_read or posedge reset)
        if (reset)
            rd_reset_sync <= 2'b11;
        else
            rd_reset_sync <= {rd_reset_sync[0], 1'b0};


    // Сброс рабочего состояния меняется только по местному clock.
    // Выходы асинхронно сбрасываемых регистров не идут прямо
    // в адреса и разрешения BRAM.
    always @(posedge clk_in_write)
        wr_reset <= wr_reset_sync[1];

    always @(posedge clk_in_read)
        rd_reset <= rd_reset_sync[1];


    assign full = wr_reset || full_reg;

    // Запрещаем внешнее рукопожатие уже при установке
    // локального сброса, до очистки read_valid_reg.
    assign read_valid = !rd_reset && read_valid_reg;
    assign empty = !read_valid;

    assign wr_take = write_enable && !full;
    // Сброс имеет приоритет в тактовых блоках; внешнее valid уже закрыто rd_reset.
    // Внутренний расчёт следующей головы не пропускает reset через сумматор.
    assign rd_take = read_valid_reg && read_ready;

    assign wr_bin_next = wr_bin + wr_take;
    // Оба варианта вычисляются заранее, до выбора по read_ready.
    assign rd_bin_plus_one = rd_bin + 1'b1;
    assign rd_gray_plus_one = (rd_bin_plus_one >> 1) ^ rd_bin_plus_one;
    assign rd_bin_next = rd_take ? rd_bin_plus_one : rd_bin;

    assign wr_gray_next = (wr_bin_next >> 1) ^ wr_bin_next;
    assign rd_gray_next = rd_take ? rd_gray_plus_one : rd_gray;

    assign head_available = (rd_gray != wr_gray_r2);
    assign following_head_available = (rd_gray_plus_one != wr_gray_r2);
    assign next_head_available = rd_take ? following_head_available : head_available;


    // Передача указателя чтения в домен записи.
    always @(posedge clk_in_write)
        if (wr_reset) begin
            rd_gray_w1 <= 0;
            rd_gray_w2 <= 0;
        end
        else begin
            rd_gray_w1 <= rd_gray;
            rd_gray_w2 <= rd_gray_w1;
        end


    // Передача указателя записи в домен чтения.
    always @(posedge clk_in_read)
        if (rd_reset) begin
            wr_gray_r1 <= 0;
            wr_gray_r2 <= 0;
        end
        else begin
            wr_gray_r1 <= wr_gray;
            wr_gray_r2 <= wr_gray_r1;
        end


    // Содержимое памяти при сбросе не очищается.
    always @(posedge clk_in_write)
        if (wr_take)
            mem[wr_bin[ADDR_WIDTH-1:0]] <= data_in;


    always @(posedge clk_in_write)
        if (wr_reset) begin
            wr_bin <= 0;
            wr_gray <= 0;
            full_reg <= 1'b0;
        end
        else begin
            wr_bin <= wr_bin_next;
            wr_gray <= wr_gray_next;

            full_reg <=
                (wr_gray_next == (rd_gray_w2 ^ FULL_MASK));
        end


    always @(posedge clk_in_read)
        if (rd_reset) begin
            rd_bin <= 0;
            rd_gray <= 0;

            data_out <= 0;
            read_valid_reg <= 1'b0;
        end
        else begin
            rd_bin <= rd_bin_next;
            rd_gray <= rd_gray_next;

            // Выходное слово сохраняется до принятия.
            // После принятия заранее выбирается следующая голова.
            if (!read_valid_reg || rd_take) begin
                read_valid_reg <= next_head_available;

                if (next_head_available)
                    data_out <= mem[rd_bin_next[ADDR_WIDTH-1:0]];
            end
        end

endmodule