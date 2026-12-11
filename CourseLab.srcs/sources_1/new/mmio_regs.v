`timescale 1ns / 1ps

module mmio_regs(
    input clk,
    input rst,

    // Интерфейс модуля выбора RAM / MMIO
    input [15:0] mmio_addr_r,
    input [15:0] mmio_addr_w,
    input [15:0] mmio_data_w,
    input mmio_re,
    input mmio_we,
    output reg [15:0] mmio_data_r,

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

    // Байт из существующего RX FIFO; чтение CPU подтверждает его забор.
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
    output reg [2:0] control,
    output reg [1:0] rx_route,
    output reg tx_owner
);

    localparam [15:0] ADDR_CONTROL  = 16'h8000;
    localparam [15:0] ADDR_STATUS   = 16'h8001;
    localparam [15:0] ADDR_ERRORS   = 16'h8002;
    localparam [15:0] ADDR_BUTTON   = 16'h8003;
    localparam [15:0] ADDR_EVENTS   = 16'h8004;
    localparam [15:0] ADDR_KEY_REQUEST = 16'h8005;

    localparam [15:0] ADDR_RX_ROUTE = 16'h8010;
    localparam [15:0] ADDR_TX_OWNER = 16'h8011;
    localparam [15:0] ADDR_CPU_TX   = 16'h8020;
    localparam [15:0] ADDR_CPU_RX   = 16'h8030;
    localparam [15:0] ADDR_COMMAND  = 16'h8040;

    localparam [15:0] ADDR_KEY_FIRST    = 16'h8100;
    localparam [15:0] ADDR_KEY_LAST     = 16'h810F;
    localparam [15:0] ADDR_BLOCK_FIRST  = 16'h8110;
    localparam [15:0] ADDR_BLOCK_LAST   = 16'h8117;
    localparam [15:0] ADDR_RESULT_FIRST = 16'h8120;
    localparam [15:0] ADDR_RESULT_LAST  = 16'h8127;

    localparam [15:0] COMMAND_KEY   = 16'h0001;
    localparam [15:0] COMMAND_BLOCK = 16'h0002;
    localparam [15:0] COMMAND_ACK   = 16'h0004;

    // Бит 6 - переполнение выходной очереди.
    // Бит 7 - недопустимое обращение MMIO.
    // Бит 8 - команда ускорителю отклонена.
    localparam [8:0] ERROR_TX_FIFO = 9'h040;
    localparam [8:0] ERROR_ACCESS  = 9'h080;
    localparam [8:0] ERROR_COMMAND = 9'h100;

    reg [8:0] error_reg;
    reg [2:0] events_reg;
    reg key_request;
    wire key_request_clear;

    wire [2:0] events_clear;

    reg [255:0] key_buffer;
    reg [127:0] block_buffer;
    reg [127:0] result_buffer;
    reg result_pending;

    wire select_key_w;
    wire select_block_w;
    wire select_result_r;

    wire read_allowed;
    wire write_allowed;
    wire invalid_read;
    wire invalid_write;
    wire invalid_rx_route;

    wire cpu_tx_request;
    wire cpu_tx_overflow;

    wire command_write;
    wire command_key;
    wire command_block;
    wire command_ack;
    wire command_error;
    wire result_ack;

    wire [8:0] status_value;
    wire [8:0] error_events;


    // Выбор адресных областей буферов
    assign select_key_w =
        (mmio_addr_w >= ADDR_KEY_FIRST) &&
        (mmio_addr_w <= ADDR_KEY_LAST);

    assign select_block_w =
        (mmio_addr_w >= ADDR_BLOCK_FIRST) &&
        (mmio_addr_w <= ADDR_BLOCK_LAST);

    // Окно 8120...8127 выровнено на восемь 16-битных слов.
    assign select_result_r =
        (mmio_addr_r[15:3] == ADDR_RESULT_FIRST[15:3]);


    // Проверка обращений
    // - CPU_TX, COMMAND, KEY и BLOCK доступны только на запись
    // - STATUS, ERRORS, BUTTON и RESULT доступны только на чтение
    // - Маршрут RX принимает значения 0, 1 и 2
    assign read_allowed =
        (mmio_addr_r == ADDR_CONTROL)  ||
        (mmio_addr_r == ADDR_STATUS)   ||
        (mmio_addr_r == ADDR_ERRORS)   ||
        (mmio_addr_r == ADDR_BUTTON)   ||
        (mmio_addr_r == ADDR_EVENTS)   ||
        (mmio_addr_r == ADDR_KEY_REQUEST) ||
        (mmio_addr_r == ADDR_RX_ROUTE) ||
        (mmio_addr_r == ADDR_TX_OWNER) ||
        (mmio_addr_r == ADDR_CPU_RX)   ||
        select_result_r;

    assign write_allowed =
        (mmio_addr_w == ADDR_EVENTS)   ||
        (mmio_addr_w == ADDR_KEY_REQUEST) ||
        (mmio_addr_w == ADDR_CONTROL)  ||
        (mmio_addr_w == ADDR_RX_ROUTE) ||
        (mmio_addr_w == ADDR_TX_OWNER) ||
        (mmio_addr_w == ADDR_CPU_TX)   ||
        (mmio_addr_w == ADDR_COMMAND)  ||
        select_key_w                  ||
        select_block_w;

    assign invalid_rx_route =
        (mmio_addr_w == ADDR_RX_ROUTE) &&
        (mmio_data_w[1:0] == 2'd3);

    assign invalid_read =
        mmio_re && !read_allowed;

    assign invalid_write =
        mmio_we && (!write_allowed || invalid_rx_route);


    // Регистр управления
    // control[0] - разрешение рабочего ввода
    // control[1] - запрос режима: 0 ENC, 1 DEC
    // control[2] - источник: 0 рабочий тракт, 1 CPU
    always @(posedge clk) // Сохранение управления от CPU
        if (rst)
            control <= 3'd0;
        else if (mmio_we && (mmio_addr_w == ADDR_CONTROL))
            control <= mmio_data_w[2:0];


    // Запрос маршрута RX
    always @(posedge clk)
        if (rst)
            rx_route <= 2'd0;
        else if (mmio_we &&
                 (mmio_addr_w == ADDR_RX_ROUTE) &&
                 !invalid_rx_route)
            rx_route <= mmio_data_w[1:0];


    // Запрос владельца TX
    always @(posedge clk)
        if (rst)
            tx_owner <= 1'b0;
        else if (mmio_we && (mmio_addr_w == ADDR_TX_OWNER))
            tx_owner <= mmio_data_w[0];


    // Запись байта в FIFO сообщений CPU
    assign cpu_tx_request =
        mmio_we && (mmio_addr_w == ADDR_CPU_TX);

    assign cpu_tx_data = mmio_data_w[7:0];

    assign cpu_tx_we =
        !rst && cpu_tx_request && !cpu_tx_full;

    assign cpu_tx_overflow =
        cpu_tx_request && cpu_tx_full;


    // Данные читаются и забираются на одном фронте. Пустое чтение не забирает байт.
    assign cpu_rx_ready =
        !rst && mmio_re && (mmio_addr_r == ADDR_CPU_RX) && cpu_rx_valid;


    // Буферы ключа и блока
    // Младший адрес соответствует младшим 16 битам.
    // Запись отдельного слова не запускает ускоритель.
    always @(posedge clk)
        if (rst)
            key_buffer <= 256'd0;
        else if (mmio_we && select_key_w)
            key_buffer[mmio_addr_w[3:0] * 16 +: 16] <= mmio_data_w;

    always @(posedge clk)
        if (rst)
            block_buffer <= 128'd0;
        else if (mmio_we && select_block_w)
            block_buffer[mmio_addr_w[2:0] * 16 +: 16] <= mmio_data_w;

    assign key_data = key_buffer;
    assign block_data = block_buffer;


    // Команды адаптеру ускорителя
    // Одна запись - одна команда. Комбинации команд запрещены.
    assign command_write =
        mmio_we && (mmio_addr_w == ADDR_COMMAND);

    assign command_key =
        command_write && (mmio_data_w == COMMAND_KEY);

    assign command_block =
        command_write && (mmio_data_w == COMMAND_BLOCK);

    assign command_ack =
        command_write && (mmio_data_w == COMMAND_ACK);

    assign command_error =
        command_write && (
            !(command_key || command_block || command_ack) ||
            (command_key   && !key_ready)                  ||
            (command_block && !block_ready)                ||
            (command_ack   && !result_pending)
        );

    // Адаптер фиксирует весь вектор на фронте valid && ready.
    // После принятия команды CPU может готовить следующий буфер.
    assign key_valid =
        !rst && command_key && key_ready;

    assign block_valid =
        !rst && command_block && block_ready;

    assign result_ack =
        !rst && command_ack && result_pending;


    // Приём и удержание результата
    // Результат принимается целиком только в свободный буфер.
    // Чтение отдельных слов не освобождает его: необходим ACK.
    assign result_ready = !rst && !result_pending;

    always @(posedge clk)
        if (rst) begin
            result_buffer <= 128'd0;
            result_pending <= 1'b0;
        end
        else if (result_valid && result_ready) begin
            result_buffer <= result_data;
            result_pending <= 1'b1;
        end
        else if (result_ack)
            result_pending <= 1'b0;


    // Подготовка состояния и ошибок
    // Биты состояния [5:2] формируются внутри модуля:
    // [5] - место в FIFO CPU, [4] - результат готов,
    // [3] - готовность принять блок, [2] - принять ключ.
    assign status_value = {
        status_in[8:6],
        !cpu_tx_full,
        result_pending,
        block_ready,
        key_ready,
        status_in[1:0]
    };

    assign error_events =
        errors_in |
        ((invalid_read || invalid_write) ? ERROR_ACCESS : 9'd0) |
        (cpu_tx_overflow ? ERROR_TX_FIFO : 9'd0) |
        (command_error ? ERROR_COMMAND : 9'd0);


    // События: [0] ключ применён, [1] ввод окончен, [2] ответ передан UART.
    // Запись единицы подтверждает событие. Новая установка важнее очистки.
    assign events_clear =
        (mmio_we && (mmio_addr_w == ADDR_EVENTS)) ?
        mmio_data_w[2:0] : 3'd0;

    // Запрос удерживается до записи 1 в бит 0. Совпавшее новое нажатие не теряется.
    assign key_request_clear = mmio_we &&
        (mmio_addr_w == ADDR_KEY_REQUEST) && mmio_data_w[0];

    always @(posedge clk)
        if (rst)
            key_request <= 1'b0;
        else
            key_request <= (key_request && !key_request_clear) || button_key;

    assign fault = |error_reg;

    always @(posedge clk)
        if (rst)
            events_reg <= 3'd0;
        else
            events_reg <= (events_reg & ~events_clear) | events_in;


    // Регистр ошибок (накопление)
    always @(posedge clk)
        if (rst)
            error_reg <= 9'd0;
        else
            error_reg <= error_reg | error_events;


    // Чтение регистров
    // Ответ сохраняется до следующего запроса чтения.
    // Пока результат не готов, чтение его области возвращает 0.
    always @(posedge clk)
        if (rst)
            mmio_data_r <= 16'd0;
        else if (mmio_re)
            case (mmio_addr_r)
                ADDR_CONTROL:
                    mmio_data_r <= {13'd0, control};

                ADDR_STATUS:
                    mmio_data_r <= {7'd0, status_value};

                ADDR_ERRORS:
                    mmio_data_r <= {7'd0, error_reg};

                ADDR_EVENTS:
                    mmio_data_r <= {13'd0, events_reg};

                ADDR_KEY_REQUEST:
                    mmio_data_r <= {15'd0, key_request};

                ADDR_BUTTON:
                    mmio_data_r <= {15'd0, button_mode};

                ADDR_RX_ROUTE:
                    mmio_data_r <= {14'd0, rx_route};

                ADDR_TX_OWNER:
                    mmio_data_r <= {15'd0, tx_owner};

                // [15] - байт есть; [9:8] - ошибки UART; [7:0] - сам байт.
                ADDR_CPU_RX:
                    mmio_data_r <= cpu_rx_valid ? {1'b1, 5'd0, cpu_rx_data} : 16'd0;

                // Постоянные срезы входят в общий параллельный выбор регистра.
                // Дополнительного такта чтения и динамического сдвига здесь нет.
                ADDR_RESULT_FIRST + 16'd0:
                    mmio_data_r <= result_pending ? result_buffer[15:0] : 16'd0;

                ADDR_RESULT_FIRST + 16'd1:
                    mmio_data_r <= result_pending ? result_buffer[31:16] : 16'd0;

                ADDR_RESULT_FIRST + 16'd2:
                    mmio_data_r <= result_pending ? result_buffer[47:32] : 16'd0;

                ADDR_RESULT_FIRST + 16'd3:
                    mmio_data_r <= result_pending ? result_buffer[63:48] : 16'd0;

                ADDR_RESULT_FIRST + 16'd4:
                    mmio_data_r <= result_pending ? result_buffer[79:64] : 16'd0;

                ADDR_RESULT_FIRST + 16'd5:
                    mmio_data_r <= result_pending ? result_buffer[95:80] : 16'd0;

                ADDR_RESULT_FIRST + 16'd6:
                    mmio_data_r <= result_pending ? result_buffer[111:96] : 16'd0;

                ADDR_RESULT_FIRST + 16'd7:
                    mmio_data_r <= result_pending ? result_buffer[127:112] : 16'd0;

                default:
                    mmio_data_r <= 16'd0;
            endcase

endmodule