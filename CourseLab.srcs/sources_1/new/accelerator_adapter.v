`timescale 1ns / 1ps

module accelerator_adapter #(
    parameter COMMAND_DEPTH = 16,
    parameter RESULT_DEPTH = 64
)(
    input clk_sys,
    input clk_core,
    input rst_sys,
    input rst_core,
    input fault,
    input [2:0] control,
    input uart_done,

    input [255:0] cpu_key,
    input cpu_key_valid,
    output cpu_key_ready,
    input [127:0] cpu_block,
    input cpu_block_valid,
    output cpu_block_ready,
    output [127:0] cpu_result,
    output cpu_result_valid,
    input cpu_result_ready,

    input [255:0] work_key,
    input work_key_valid,
    output work_key_ready,
    input [127:0] work_block,
    input work_block_valid,
    input work_block_last,
    output work_block_ready,
    output [127:0] work_result,
    output work_result_valid,
    output work_result_last,
    input work_result_ready,

    output key_applied,
    output data_accepted,
    output busy,
    output keys_ready,
    output mode_dec,
    output reg work_pending,
    output overflow
);

    localparam CONFIG = 2'd0;
    localparam KEY = 2'd1;
    localparam BLOCK = 2'd2;
    // Минимум 64 результата. Все резервы и возвратные токены используют ту же ёмкость.
    localparam RESULT_CAPACITY = (RESULT_DEPTH < 64) ? 64 : RESULT_DEPTH;
    localparam CREDIT_W = $clog2(RESULT_CAPACITY + 1);

    wire fifo_reset;
    reg config_sent;
    reg [1:0] sent_config;
    wire config_needed;
    wire command_full;
    reg [259:0] command_write_data;
    reg command_write;
    // Выход FIFO до дополнительной регистровой ступени.
    wire [259:0] command_fifo_data;
    wire command_fifo_valid;
    wire command_fifo_ready;
    wire command_load;

    // Принятая из FIFO команда. Хранится до принятия потребителем.
    reg [259:0] command;
    reg command_valid;

    wire command_take;
    wire [1:0] kind;

    wire [130:0] returned;
    wire returned_valid;
    wire returned_take;
    wire returned_full;
    wire return_write;
    wire [130:0] return_data;

    wire credit_full;
    wire credit_valid;
    wire credit_data;
    reg [CREDIT_W-1:0] credits;
    wire issue;
    wire can_issue;
    wire key_issue;
    wire block_issue;
    wire config_take;

    wire [1279:0] prepared_keys;
    wire prepared_valid;
    wire prepared_ready;
    wire loader_ready;
    wire key_pending;
    wire core_keys_ready;
    wire core_input_ready;
    wire [127:0] core_result;
    wire core_result_valid;
    wire core_result_last;
    wire core_busy;
    wire switch_pulse;
    wire mode_request;
    reg mode_button;
    reg actual_mode;
    reg active_source;
    reg switch_pending;
    reg core_overflow;
    wire key_commit;

    reg [1:0] busy_sync;
    reg [1:0] keys_sync;
    reg [1:0] mode_sync;
    reg [1:0] error_sync;
    reg [1:0] fault_sync;

    assign fifo_reset = rst_sys || rst_core;
    assign config_needed = !config_sent || (sent_config != control[2:1]);
    assign cpu_key_ready = !rst_sys && !fault && control[2] && !config_needed && !command_full;
    assign cpu_block_ready = cpu_key_ready && !cpu_key_valid;
    assign work_key_ready = !rst_sys && !fault && !control[2] && control[0] &&
                            !config_needed && !command_full;
    assign work_block_ready = work_key_ready && !work_key_valid;
    assign data_accepted = work_block_valid && work_block_ready && work_block_last;

    // Одна очередь сохраняет порядок конфигурации, ключей и блоков между доменами.
    // Поля: тип[259:258], ENC/DEC[257], источник[256], данные[255:0].
    always @(*) begin
        command_write = 1'b0;
        command_write_data = 260'd0;
        if (!rst_sys && !command_full) begin
            if (config_needed) begin
                command_write = 1'b1;
                command_write_data = {CONFIG, control[1], control[2], 256'd0};
            end
            else if (cpu_key_valid && cpu_key_ready) begin
                command_write = 1'b1;
                command_write_data = {KEY, control[1], 1'b1, cpu_key};
            end
            else if (cpu_block_valid && cpu_block_ready) begin
                command_write = 1'b1;
                command_write_data = {BLOCK, control[1], 1'b1, 128'd0, cpu_block};
            end
            else if (work_key_valid && work_key_ready) begin
                command_write = 1'b1;
                command_write_data = {KEY, control[1], 1'b0, work_key};
            end
            else if (work_block_valid && work_block_ready) begin
                command_write = 1'b1;
                // Для рабочего блока bit 128 хранит last; CPU всегда запускает один блок.
                command_write_data = {BLOCK, control[1], 1'b0, 127'd0, work_block_last, work_block};
            end
        end
    end

    always @(posedge clk_sys)
        if (rst_sys) begin
            config_sent <= 1'b0;
            sent_config <= 2'd0;
            work_pending <= 1'b0;
        end
        else begin
            if (command_write && config_needed) begin
                config_sent <= 1'b1;
                sent_config <= control[2:1];
            end
            if (work_block_valid && work_block_ready)
                work_pending <= 1'b1;
            else if (uart_done)
                work_pending <= 1'b0;
        end

        FIFO #(
        .WORD_SIZE(260),
        .FIFO_DEPTH(COMMAND_DEPTH)
    ) COMMANDS (
        .reset(fifo_reset),

        .clk_in_write(clk_sys),
        .data_in(command_write_data),
        .write_enable(command_write),
        .full(command_full),

        .clk_in_read(clk_core),
        .read_ready(command_fifo_ready),
        .data_out(command_fifo_data),
        .read_valid(command_fifo_valid),
        .empty()
    );


    // Готовность FIFO зависит только от свободного места в буфере.
    // Готовность Кузнечика не участвует в этой комбинационной цепи.
    assign command_fifo_ready =
        !rst_core && !command_valid;

    assign command_load =
        command_fifo_valid && command_fifo_ready;


    // Данные не сбрасываются: до установки valid они не используются.
    // Следующая загрузка полностью перезаписывает сохранённое слово.
    always @(posedge clk_core)
        if (command_load)
            command <= command_fifo_data;


    // Загрузка и освобождение выполняются в разные такты.
    // Это исключает зависимость command_fifo_ready от command_take.
    always @(posedge clk_core)
        if (rst_core)
            command_valid <= 1'b0;
        else if (command_load)
            command_valid <= 1'b1;
        else if (command_take)
            command_valid <= 1'b0;
    
    assign kind         = command[259:258];
    assign mode_request = !rst_core && command_valid && (kind == CONFIG) &&
                          !core_busy && !key_pending && (actual_mode != command[257]) &&
                          !switch_pending;
    assign config_take  = !rst_core && command_valid && (kind == CONFIG) && !core_busy && !key_pending &&
                          (actual_mode == command[257]) && !switch_pending;
    assign can_issue    = !rst_core && !fault_sync[1] && (credits != 0) && !returned_full;
    // Одна голова очереди задаёт либо KEY, либо BLOCK. При KEY valid данных
    // равен нулю, поэтому допуск ключа не зависит от комбинационной готовности BLOCK.
    // loader_ready учитывает pending; busy запрещает менять ключ внутри сообщения.
    assign key_issue    = command_valid && (kind == KEY) && can_issue && !core_busy && loader_ready;
    assign block_issue  = command_valid && (kind == BLOCK) && can_issue && core_input_ready;
    assign command_take = config_take || key_issue || block_issue;
    assign issue        = key_issue || block_issue;

    // Запрос проходит через регистр. Ожидание начинается при его формировании.
    always @(posedge clk_core)
        if (rst_core) begin
            actual_mode <= 1'b0;
            active_source <= 1'b0;
            switch_pending <= 1'b0;
            mode_button <= 1'b0;
            fault_sync <= 2'd0;
        end
        else begin
            fault_sync <= {fault_sync[0], fault};

            mode_button <= mode_request;

            if (mode_request)
                switch_pending <= 1'b1;

            if (switch_pulse) begin
                actual_mode <= !actual_mode;
                switch_pending <= 1'b0;
            end

            if (config_take)
                active_source <= command[256];
        end

    kuz_key_loader KEY_LOADER (
        .clk_core(clk_core), .rst_core(rst_core), .clk_keys(clk_sys), .rst_keys(rst_sys),
        .start_key_input(command[255:0]), .key_input_valid(key_issue),
        .key_input_ready(loader_ready), .key_update_pending(key_pending),
        .round_keys(prepared_keys), .round_keys_valid(prepared_valid), .round_keys_ready(prepared_ready)
    );

    kuz_TOP KUZ (
        .clk(clk_core), .rst(rst_core), .btn_pulse(mode_button),
        .round_keys_input(prepared_keys), .round_keys_input_valid(prepared_valid),
        .round_keys_input_ready(prepared_ready), .key_update_pending(key_pending),
        .key_update_allowed(), .round_keys_ready(core_keys_ready),
        .data_input(command[127:0]), .data_input_valid(command_valid && (kind == BLOCK) && can_issue),
        .data_input_last(command[256] || command[128]), .data_input_ready(core_input_ready),
        .data_output(core_result), .data_output_valid(core_result_valid),
        .data_output_last(core_result_last), .busy_all_message(core_busy), .switch_mode_pulse(switch_pulse)
    );

    assign key_commit = prepared_valid && prepared_ready;
    assign return_write = !rst_core && (key_commit || core_result_valid);
    assign return_data = {
        key_commit,
        active_source,
        core_result_last,
        core_result
    };

    FIFO #(.WORD_SIZE(131), .FIFO_DEPTH(RESULT_CAPACITY)) RESULTS (
        .reset(fifo_reset), .clk_in_write(clk_core), .data_in(return_data),
        .write_enable(return_write), .full(returned_full), .clk_in_read(clk_sys),
        .read_ready(returned_take), .data_out(returned), .read_valid(returned_valid), .empty()
    );

    // Каждый запуск заранее занимает одно место результата. Потребление возвращает
    // токен через отдельную FIFO, поэтому задержка CDC не завышает свободную ёмкость.
    FIFO #(.WORD_SIZE(1), .FIFO_DEPTH(RESULT_CAPACITY)) CREDITS (
        .reset(fifo_reset), .clk_in_write(clk_sys), .data_in(1'b1),
        .write_enable(returned_take), .full(credit_full), .clk_in_read(clk_core),
        .read_ready(!rst_core), .data_out(credit_data), .read_valid(credit_valid), .empty()
    );

    always @(posedge clk_core)
        if (rst_core) begin
            credits <= RESULT_CAPACITY;
            core_overflow <= 1'b0;
        end
        else begin
            case ({issue, credit_valid})
                2'b10: credits <= credits - 1'b1;
                2'b01: credits <= credits + 1'b1;
                default: credits <= credits;
            endcase
            if ((return_write && returned_full) || (key_commit && core_result_valid))
                core_overflow <= 1'b1;
        end

    assign cpu_result = returned[127:0];
    assign work_result = returned[127:0];
    assign work_result_last = returned[128];
    assign cpu_result_valid = !rst_sys && returned_valid && !credit_full && !returned[130] && returned[129];
    assign work_result_valid = !rst_sys && !fault && returned_valid && !credit_full &&
                               !returned[130] && !returned[129];
    assign returned_take = !rst_sys && returned_valid && !credit_full &&
        (returned[130] || (returned[129] ? cpu_result_ready : (work_result_ready || fault)));
    assign key_applied = returned_take && returned[130];

    always @(posedge clk_sys)
        if (rst_sys) begin
            busy_sync <= 2'd0;
            keys_sync <= 2'd0;
            mode_sync <= 2'd0;
            error_sync <= 2'd0;
        end
        else begin
            busy_sync <= {busy_sync[0], core_busy};
            keys_sync <= {keys_sync[0], core_keys_ready};
            mode_sync <= {mode_sync[0], actual_mode};
            error_sync <= {error_sync[0], core_overflow};
        end

    assign busy = busy_sync[1];
    assign keys_ready = keys_sync[1];
    assign mode_dec = mode_sync[1];
    assign overflow = error_sync[1];

endmodule
