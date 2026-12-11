`timescale 1ns / 1ps

// Один CPU_TOP. Программа загружается через штатные порты, периферия задаётся сигналами TB.
// Внутренние сигналы шины только наблюдаются; память и регистры DUT из TB не изменяются.
// HOLD пока не проверяется: его выполнение в текущем CPU не реализовано.

module tb_cpu_top;

    localparam [4:0] OP_NOPE = 5'd0;
    localparam [4:0] OP_MOV  = 5'd1;
    localparam [4:0] OP_LTM  = 5'd2;
    localparam [4:0] OP_MTR  = 5'd3;
    localparam [4:0] OP_MTRI = 5'd4;
    localparam [4:0] OP_RTM  = 5'd5;
    localparam [4:0] OP_RTMI = 5'd6;
    localparam [4:0] OP_ADD  = 5'd7;
    localparam [4:0] OP_SUB  = 5'd8;
    localparam [4:0] OP_AND  = 5'd9;
    localparam [4:0] OP_OR   = 5'd10;
    localparam [4:0] OP_XOR  = 5'd11;
    localparam [4:0] OP_SHL  = 5'd12;
    localparam [4:0] OP_SHR  = 5'd13;
    localparam [4:0] OP_JMP  = 5'd14;
    localparam [4:0] OP_JMPC = 5'd15;
    localparam [4:0] OP_JMPL = 5'd16;

    localparam [15:0] FINISH_ADDR = 16'h03FE;
    localparam [15:0] FINISH_DATA = 16'hCAFE;

    localparam [255:0] TEST_KEY =
        256'h8899aabbccddeeff0011223344556677fedcba98765432100123456789abcdef;
    localparam [127:0] TEST_BLOCK =
        128'h1122334455667700ffeeddccbbaa9988;
    localparam [127:0] TEST_RESULT =
        128'h7f679d90bebc24305a468d42b9d4edcd;

    reg clk;
    reg rst;
    reg cpu_en;
    reg [9:0] prog_pc;
    reg [31:0] prog_data;
    reg prog_cmd_ready;

    reg [8:0] status_in;
    reg [8:0] errors_in;
    reg [2:0] events_in;
    wire fault;
    reg button_mode;
    reg cpu_tx_full;
    reg [9:0] cpu_rx_data;
    reg cpu_rx_valid;
    wire cpu_rx_ready;
    reg key_ready;
    reg block_ready;
    reg [127:0] result_data;
    reg result_valid;

    wire [7:0] cpu_tx_data;
    wire cpu_tx_we;
    wire [255:0] key_data;
    wire key_valid;
    wire [127:0] block_data;
    wire block_valid;
    wire result_ready;
    wire [2:0] control;
    wire [1:0] rx_route;
    wire tx_owner;

    reg [31:0] program_words [0:1023];
    reg [15:0] expected_addr [0:255];
    reg [15:0] expected_data [0:255];
    reg [7:0] expected_tx [0:255];

    integer TESTS;
    integer PASSED;
    integer program_length;
    integer expected_writes;
    integer write_seen;
    integer expected_tx_count;
    integer tx_seen;
    integer expected_key_count;
    integer key_seen;
    integer expected_block_count;
    integer block_seen;
    integer result_seen;
    integer branch_slot;
    integer poll_slot;
    integer word_index;

    reg firmware_test;
    reg fw_bad_result;
    reg fw_protocol_error;
    integer fw_key_delay;
    integer fw_result_delay;
    integer fw_rx_index;
    integer fw_data_delay;
    integer fw_uart_delay;
    reg fw_user_key_given;
    reg fw_data_given;
    reg [127:0] fw_result_data;


    CPU_TOP DUT (
        .clk(clk),
        .rst(rst),
        .cpu_en(cpu_en),
        .prog_pc(prog_pc),
        .prog_data(prog_data),
        .prog_cmd_ready(prog_cmd_ready),

        .status_in(status_in),
        .errors_in(errors_in),
        .events_in(events_in),
        .fault(fault),
        .button_mode(button_mode),
        .button_key(1'b0),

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


    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // Проверяются обращения до NBA: именно эти значения принимаются на фронте.
    // Ошибочные обращения тоже входят в последовательность запросов CPU.
    always @(posedge clk) begin
        if (!rst) begin
            check((DUT.mem_re === 1'b0 || DUT.mem_re === 1'b1) &&
                  (DUT.mem_we === 1'b0 || DUT.mem_we === 1'b1),
                  "Unknown memory enable");

            if (!cpu_en)
                check(DUT.mem_re === 1'b0 && DUT.mem_we === 1'b0,
                      "Disabled CPU issued a memory request");

            if (DUT.mem_we && !firmware_test) begin
                check(write_seen < expected_writes, "Unexpected CPU write");
                if (DUT.mem_addr_w !== expected_addr[write_seen] ||
                    DUT.mem_data_w !== expected_data[write_seen]) begin
                    $display("WRITE %0d: got [%04h]=%04h; expected [%04h]=%04h",
                             write_seen, DUT.mem_addr_w, DUT.mem_data_w,
                             expected_addr[write_seen], expected_data[write_seen]);
                    check(1'b0, "CPU write address, order or data mismatch");
                end
                write_seen = write_seen + 1;
            end

            if (cpu_tx_we) begin
                check(cpu_en && !cpu_tx_full && tx_seen < expected_tx_count,
                      "Unexpected or blocked CPU TX transfer");
                check(cpu_tx_data === expected_tx[tx_seen], "CPU TX byte mismatch");
                tx_seen = tx_seen + 1;
            end

            if (firmware_test && cpu_rx_valid && cpu_rx_ready)
                fw_rx_index = fw_rx_index + 1;

            if (key_valid) begin
                check(cpu_en && key_ready && key_seen < expected_key_count,
                      "Unexpected or repeated key transfer");
                check(key_data === TEST_KEY, "Key vector or word order mismatch");
                key_seen = key_seen + 1;
                if (firmware_test)
                    fw_key_delay = 3;
            end

            if (block_valid) begin
                check(cpu_en && block_ready && block_seen < expected_block_count,
                      "Unexpected or repeated block transfer");
                if (firmware_test) begin
                    check(block_data === (block_seen == 0 ? TEST_BLOCK : TEST_RESULT),
                          "Firmware selftest input mismatch");
                    fw_result_data = (block_seen == 0) ? TEST_RESULT : TEST_BLOCK;
                    if (fw_bad_result && block_seen == 0)
                        fw_result_data = fw_result_data ^ 128'd1;
                    fw_result_delay = 4;
                end
                else
                    check(block_data === TEST_BLOCK, "Block vector or word order mismatch");
                block_seen = block_seen + 1;
            end

            if (result_valid && result_ready)
                result_seen = result_seen + 1;
        end
    end


    // Модель внешних ответов для программы из prog.mem, без дополнительных DUT.
    // Событие окончания UART приходит раньше входа программы в ожидание этого события.
    always @(negedge clk)
        if (firmware_test && !rst) begin
            events_in = 3'd0;
            status_in[7] = tx_owner;
            status_in[6] = control[1];

            if (fw_key_delay > 0) begin
                if (fw_key_delay == 1) begin
                    events_in[0] = 1'b1;
                    status_in[1] = 1'b1;
                end
                fw_key_delay = fw_key_delay - 1;
            end

            if (result_valid && !result_ready)
                result_valid = 1'b0;

            if (fw_result_delay > 0) begin
                if (fw_result_delay == 1) begin
                    result_data = fw_result_data;
                    result_valid = 1'b1;
                end
                fw_result_delay = fw_result_delay - 1;
            end

            cpu_rx_valid = 1'b0;
            if (rx_route == 2'd1 && !fw_user_key_given) begin
                fw_user_key_given = 1'b1;
                if (fw_protocol_error)
                    errors_in = 9'h001;
            end
            // Ключ приходит байтами; подтверждение применения даёт ответ на key_valid выше.
            if (rx_route == 2'd1 && !fw_protocol_error && fw_rx_index < 66) begin
                cpu_rx_valid = 1'b1;
                if (fw_rx_index < 64)
                    cpu_rx_data = {2'd0, hex_ascii(TEST_KEY[255 - fw_rx_index*4 -: 4])};
                else if (fw_rx_index == 64)
                    cpu_rx_data = 10'h00D;
                else
                    cpu_rx_data = 10'h00A;
            end

            if (rx_route == 2'd2 && !fw_data_given) begin
                fw_data_given = 1'b1;
                fw_data_delay = 3;
                fw_uart_delay = 9;
            end
            if (fw_data_delay > 0) begin
                if (fw_data_delay == 1)
                    events_in[1] = 1'b1;
                fw_data_delay = fw_data_delay - 1;
            end
            if (fw_uart_delay > 0) begin
                if (fw_uart_delay == 1)
                    events_in[2] = 1'b1;
                fw_uart_delay = fw_uart_delay - 1;
            end
        end
        else begin
            cpu_rx_valid = 1'b0;
            cpu_rx_data = 10'd0;
        end

    function [7:0] hex_ascii;
        input [3:0] nibble;
        begin
            if (nibble < 4'd10)
                hex_ascii = 8'h30 + nibble;
            else
                hex_ascii = 8'h41 + nibble - 4'd10;
        end
    endfunction


    task begin_test;
        input [8*100-1:0] name;
        begin
            TESTS = TESTS + 1;
            $display("\nTEST %0d: %0s", TESTS, name);
        end
    endtask

    task check;
        input condition;
        input [8*140-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL: TEST %0d: %0s", TESTS, message);
                $finish;
            end
        end
    endtask

    task pass_test;
        begin
            PASSED = PASSED + 1;
            $display("TEST %0d: PASS", TESTS);
        end
    endtask

    task sample_edge;
        begin
            @(posedge clk);
            #0.2;
        end
    endtask

    function [31:0] instruction;
        input [4:0] opcode;
        input [4:0] r1;
        input [4:0] r2;
        input [15:0] field;
        begin
            instruction = {opcode, r1, r2, field, 1'b0};
        end
    endfunction

    task prepare_program;
        integer index;
        begin
            check(cpu_en === 1'b0, "Program prepared while CPU is running");
            program_length = 0;
            expected_writes = 0;
            write_seen = 0;
            expected_tx_count = 0;
            tx_seen = 0;
            expected_key_count = 0;
            key_seen = 0;
            expected_block_count = 0;
            block_seen = 0;
            result_seen = 0;

            for (index = 0; index < 1024; index = index + 1)
                program_words[index] = instruction(OP_NOPE, 0, 0, 16'd0);
        end
    endtask

    task emit;
        input [4:0] opcode;
        input [4:0] r1;
        input [4:0] r2;
        input [15:0] field;
        begin
            check(program_length < 1024, "Program exceeds instruction memory");
            program_words[program_length] = instruction(opcode, r1, r2, field);
            program_length = program_length + 1;
        end
    endtask

    task expect_write;
        input [15:0] address;
        input [15:0] value;
        begin
            check(expected_writes < 256, "Expected write list overflow");
            expected_addr[expected_writes] = address;
            expected_data[expected_writes] = value;
            expected_writes = expected_writes + 1;
        end
    endtask

    task emit_store;
        input [4:0] source;
        input [15:0] address;
        input [15:0] value;
        begin
            emit(OP_RTM, source, 0, address);
            expect_write(address, value);
        end
    endtask

    // Завершение наблюдается по записи маркера. После него - NOPE и JMP на себя,
    // поэтому TB не зависит от пока отсутствующей реализации HOLD.
    task finish_program;
        integer index;
        begin
            emit(OP_LTM, 31, 0, FINISH_DATA);
            emit_store(31, FINISH_ADDR, FINISH_DATA);
            for (index = 0; index < 4; index = index + 1)
                emit(OP_NOPE, 0, 0, 16'd0);
            emit(OP_JMP, 0, 0, program_length);
        end
    endtask

    task reset_top;
        begin
            @(negedge clk);
            rst = 1'b1;
            cpu_en = 1'b0;
            prog_cmd_ready = 1'b0;
            prog_pc = 10'd0;
            prog_data = 32'd0;
            status_in = 9'h103;
            errors_in = 9'd0;
            events_in = 3'd0;
            button_mode = 1'b0;
            cpu_tx_full = 1'b0;
            cpu_rx_data = 10'd0;
            cpu_rx_valid = 1'b0;
            key_ready = 1'b1;
            block_ready = 1'b1;
            result_data = 128'd0;
            result_valid = 1'b0;

            repeat (4) sample_edge;
            check(fault === 1'b0, "Reset did not clear fault");
            check(control === 3'd0 && rx_route === 2'd0 && tx_owner === 1'b0,
                  "Reset did not clear MMIO control");
            check(key_data === 256'd0 && block_data === 128'd0,
                  "Reset did not clear staging buffers");
            check(cpu_tx_we === 1'b0 && key_valid === 1'b0 &&
                  block_valid === 1'b0 && result_ready === 1'b0,
                  "Transfer is active during reset");

            @(negedge clk);
            rst = 1'b0;
            sample_edge;
            check(result_ready === 1'b1, "Result buffer did not return to empty");
            prepare_program;
        end
    endtask

    task load_program;
        integer index;
        begin
            check(cpu_en === 1'b0 && rst === 1'b0, "Invalid programming state");
            for (index = 0; index < program_length; index = index + 1) begin
                @(negedge clk);
                prog_pc = index;
                prog_data = program_words[index];
                prog_cmd_ready = 1'b1;
                sample_edge;
            end
            @(negedge clk);
            prog_cmd_ready = 1'b0;
            prog_pc = 10'd0;
            prog_data = 32'd0;
            check(write_seen == 0, "CPU executed during programming");
        end
    endtask

    task run_program;
        input integer limit;
        integer elapsed;
        begin
            @(negedge clk);
            cpu_en = 1'b1;
            elapsed = 0;
            while (write_seen < expected_writes && elapsed < limit) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(write_seen == expected_writes, "Program timeout or missing write");

            // Лишние эффекты после завершения и на младших командах JMP запрещены.
            repeat (8) sample_edge;
            check(tx_seen == expected_tx_count && key_seen == expected_key_count &&
                  block_seen == expected_block_count, "Missing peripheral transfer");
            @(negedge clk);
            cpu_en = 1'b0;
            repeat (3) sample_edge;
        end
    endtask

    task send_result;
        input [127:0] value;
        begin
            @(negedge clk);
            check(result_ready === 1'b1, "Result buffer is not ready");
            result_data = value;
            result_valid = 1'b1;
            sample_edge;
            check(result_ready === 1'b0, "Result was not captured");
            repeat (3) begin
                sample_edge;
                check(result_ready === 1'b0, "Result was released without ACK");
            end
            @(negedge clk);
            result_valid = 1'b0;
            result_data = ~value;
        end
    endtask


    task run_preloaded_firmware;
        reg [8*200-1:0] expected_text;
        integer length;
        integer index;
        integer elapsed;
        begin
            begin_test("PRELOADED FIRMWARE SELFTEST AND WORK CYCLE");
            reset_top;
            expected_text = {
                "CPU work", 8'h0D, 8'h0A,
                "tests passed", 8'h0D, 8'h0A,
                "mode ENC", 8'h0D, 8'h0A,
                "input key", 8'h0D, 8'h0A,
                "key loaded", 8'h0D, 8'h0A,
                "input data", 8'h0D, 8'h0A,
                "input data", 8'h0D, 8'h0A
            };
            length = 81;
            expected_tx_count = length;
            for (index = 0; index < length; index = index + 1)
                expected_tx[index] = expected_text[(length-1-index)*8 +: 8];
            expected_key_count = 2;
            expected_block_count = 2;
            fw_key_delay = 0;
            fw_result_delay = 0;
            fw_rx_index = 0;
            fw_data_delay = 0;
            fw_uart_delay = 0;
            fw_user_key_given = 0;
            fw_data_given = 0;
            firmware_test = 1;
            @(negedge clk);
            cpu_en = 1;
            elapsed = 0;
            while (!(tx_seen == length && rx_route == 2'd2 && tx_owner == 0) && elapsed < 50000) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(tx_seen == length && rx_route == 2'd2 && tx_owner == 0,
                  "Preloaded firmware did not complete its work cycle");
            check(key_seen == 2 && fw_rx_index == 66 && block_seen == 2 && result_seen == 2 &&
                  control === 3'd1 && fault === 0, "Firmware selftest or ready state mismatch");
            @(negedge clk);
            cpu_en = 0;
            #0.1;
            firmware_test = 0;
            events_in = 0;
            repeat (3) sample_edge;
            pass_test;
        end
    endtask


    task run_firmware_error;
        input bad_result;
        reg [8*100-1:0] expected_text;
        integer length;
        integer index;
        integer elapsed;
        begin
            reset_top;
            // Повторная загрузка того же образа через штатные порты после старых тестов PROG.
            $readmemh("prog.mem", program_words);
            program_length = 1024;
            load_program;
            if (bad_result) begin
                expected_text = {"CPU work", 8'h0D, 8'h0A, 8'h0D, 8'h0A,
                                 "selftest failed; reset device", 8'h0D, 8'h0A};
                length = 43;
            end
            else begin
                expected_text = {"CPU work", 8'h0D, 8'h0A,
                                 "tests passed", 8'h0D, 8'h0A,
                                 "mode ENC", 8'h0D, 8'h0A,
                                 "input key", 8'h0D, 8'h0A, 8'h0D, 8'h0A,
                                 "protocol error; reset device", 8'h0D, 8'h0A};
                length = 77;
            end
            expected_tx_count = length;
            for (index = 0; index < length; index = index + 1)
                expected_tx[index] = expected_text[(length-1-index)*8 +: 8];
            expected_key_count = 1;
            expected_block_count = bad_result ? 1 : 2;
            fw_key_delay = 0;
            fw_result_delay = 0;
            fw_rx_index = 0;
            fw_data_delay = 0;
            fw_uart_delay = 0;
            fw_user_key_given = 0;
            fw_data_given = 0;
            fw_bad_result = bad_result;
            fw_protocol_error = !bad_result;
            firmware_test = 1;
            @(negedge clk);
            cpu_en = 1;
            elapsed = 0;
            while (!(tx_seen == length && tx_owner == 0) && elapsed < 20000) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(tx_seen == length && tx_owner == 0, "Firmware error message is missing");
            check(control === 0 && rx_route === 0 && fault === !bad_result,
                  "Firmware error did not close the working input");
            repeat (8) sample_edge;
            @(negedge clk);
            cpu_en = 0;
            #0.1;
            firmware_test = 0;
            fw_bad_result = 0;
            fw_protocol_error = 0;
            events_in = 0;
            pass_test;
        end
    endtask


    initial begin
        TESTS = 0;
        PASSED = 0;
        firmware_test = 0;
        fw_bad_result = 0;
        fw_protocol_error = 0;
        fw_key_delay = 0;
        fw_result_delay = 0;
        fw_rx_index = 0;
        fw_data_delay = 0;
        fw_uart_delay = 0;
        fw_user_key_given = 0;
        fw_data_given = 0;
        fw_result_data = 0;
        events_in = 0;
        program_length = 0;
        expected_writes = 0;
        write_seen = 0;
        expected_tx_count = 0;
        tx_seen = 0;
        expected_key_count = 0;
        key_seen = 0;
        expected_block_count = 0;
        block_seen = 0;
        result_seen = 0;
        rst = 1'b1;
        cpu_en = 1'b0;
        prog_pc = 10'd0;
        prog_data = 32'd0;
        prog_cmd_ready = 1'b0;
        status_in = 9'd0;
        errors_in = 9'd0;
        button_mode = 1'b0;
        cpu_tx_full = 1'b0;
        cpu_rx_data = 10'd0;
        cpu_rx_valid = 1'b0;
        key_ready = 1'b0;
        block_ready = 1'b0;
        result_data = 128'd0;
        result_valid = 1'b0;

        // 1. Старт из prog.mem без записи через программатор.
        run_preloaded_firmware;

        // 2. Сброс, запуск с PC=0, последний адрес PROG и регистр R31.
        begin_test("RESET, PROGRAM ADDRESS 1023 AND REGISTER 31");
        reset_top;
        program_length = 1024;
        program_words[0] = instruction(OP_JMP, 0, 0, 16'd1023);
        program_words[1023] = instruction(OP_JMP, 0, 0, 16'd4);
        program_words[4] = instruction(OP_LTM, 31, 0, FINISH_DATA);
        program_words[5] = instruction(OP_RTM, 31, 0, FINISH_ADDR);
        program_words[8] = instruction(OP_JMP, 0, 0, 16'd8);
        expect_write(FINISH_ADDR, FINISH_DATA);
        load_program;
        run_program(100);
        pass_test;

        // 3. Зависимые операции без ручных NOPE, переполнение и логические сдвиги.
        begin_test("ALU RAW CHAIN, 16-BIT WRAP AND ORDINARY REGISTER ZERO");
        reset_top;
        emit(OP_LTM, 1, 0, 16'hFFF0);
        emit(OP_LTM, 2, 0, 16'h0030);
        emit(OP_ADD, 3, 1, 16'd2);
        emit(OP_SUB, 4, 3, 16'd2);
        emit(OP_AND, 5, 4, 16'd2);
        emit(OP_OR, 6, 3, 16'd2);
        emit(OP_XOR, 7, 6, 16'd2);
        emit(OP_MOV, 8, 4, 16'd0);
        emit(OP_SHL, 9, 8, 16'd0);
        emit(OP_SHR, 10, 9, 16'd0);
        emit(OP_LTM, 0, 0, 16'h8001);
        emit(OP_SHR, 11, 0, 16'd0);
        emit_store(3, 16'h0020, 16'h0020);
        emit_store(4, 16'h0021, 16'hFFF0);
        emit_store(5, 16'h0022, 16'h0030);
        emit_store(6, 16'h0023, 16'h0030);
        emit_store(7, 16'h0024, 16'h0000);
        emit_store(8, 16'h0025, 16'hFFF0);
        emit_store(9, 16'h0026, 16'hFFE0);
        emit_store(10, 16'h0027, 16'h7FF0);
        emit_store(11, 16'h0028, 16'h4000);
        emit_store(0, 16'h0029, 16'h8001);
        finish_program;
        load_program;
        run_program(300);
        pass_test;

        // 4. Прямая/косвенная адресация, обе границы RAM и перенос адреса через FFFF.
        begin_test("RAM LOAD STORE, INDIRECT ACCESS AND ADDRESS WRAP");
        reset_top;
        emit(OP_LTM, 1, 0, 16'hA55A);
        emit_store(1, 16'h0000, 16'hA55A);
        emit(OP_LTM, 2, 0, 16'h1234);
        emit_store(2, 16'h03FF, 16'h1234);
        emit(OP_MTR, 8, 0, 16'h03FF);
        emit(OP_LTM, 2, 0, 16'h03F0);
        emit(OP_LTM, 3, 0, 16'hBEEF);
        emit(OP_RTMI, 3, 2, 16'h000F);
        expect_write(16'h03FF, 16'hBEEF);
        emit(OP_MTRI, 4, 2, 16'h000F);
        emit(OP_MTR, 5, 0, 16'h0000);
        emit(OP_LTM, 6, 0, 16'h0002);
        emit(OP_MTRI, 7, 6, 16'hFFFE);
        emit_store(4, 16'h0010, 16'hBEEF);
        emit_store(5, 16'h0011, 16'hA55A);
        emit_store(7, 16'h0012, 16'hA55A);
        emit_store(8, 16'h0013, 16'h1234);
        finish_program;
        load_program;
        run_program(300);
        pass_test;

        // 5. Взятые переходы отменяют две младшие записи, невзятые сохраняют их.
        begin_test("JMP JMPC JMPL, UNSIGNED COMPARE AND CANCELLED WRITES");
        reset_top;
        emit(OP_LTM, 1, 0, 16'h0001);
        emit(OP_LTM, 2, 0, 16'hFFFF);
        branch_slot = program_length;
        emit(OP_JMPL, 1, 2, 16'd0);
        emit(OP_RTM, 1, 0, 16'h8000);
        emit(OP_RTM, 1, 0, 16'h8020);
        program_words[branch_slot] = instruction(OP_JMPL, 1, 2, program_length);
        emit(OP_ADD, 3, 1, 16'd1);
        emit(OP_LTM, 4, 0, 16'h0002);
        branch_slot = program_length;
        emit(OP_JMPC, 3, 4, 16'd0);
        emit(OP_RTM, 1, 0, 16'h8010);
        emit(OP_RTM, 1, 0, 16'h8020);
        program_words[branch_slot] = instruction(OP_JMPC, 3, 4, program_length);
        branch_slot = program_length;
        emit(OP_JMPC, 1, 2, 16'd0);
        emit_store(1, 16'h0030, 16'h0001);
        program_words[branch_slot] = instruction(OP_JMPC, 1, 2, program_length);
        branch_slot = program_length;
        emit(OP_JMPL, 2, 1, 16'd0);
        emit_store(2, 16'h0031, 16'hFFFF);
        program_words[branch_slot] = instruction(OP_JMPL, 2, 1, program_length);
        branch_slot = program_length;
        emit(OP_JMP, 0, 0, 16'd0);
        emit(OP_RTM, 1, 0, 16'h8000);
        emit(OP_RTM, 1, 0, 16'h8020);
        program_words[branch_slot] = instruction(OP_JMP, 0, 0, program_length);
        finish_program;
        load_program;
        run_program(300);
        check(control === 3'd0 && rx_route === 2'd0, "Cancelled MMIO write escaped");
        pass_test;

        // 6. Последовательные чтения из разных устройств проверяют выбор ответа.
        begin_test("RAM MMIO RESPONSE SELECTION, CONTROL AND ROUTE READBACK");
        reset_top;
        button_mode = 1'b1;
        status_in = 9'h13F;
        emit(OP_LTM, 1, 0, 16'hD00D);
        emit_store(1, 16'h0000, 16'hD00D);
        emit(OP_MTR, 2, 0, 16'h0000);
        emit(OP_MTR, 3, 0, 16'h8001);
        emit(OP_MTR, 4, 0, 16'h8003);
        emit(OP_MTR, 5, 0, 16'h0000);
        emit_store(2, 16'h0040, 16'hD00D);
        emit_store(3, 16'h0041, 16'h012F);
        emit_store(4, 16'h0042, 16'h0001);
        emit_store(5, 16'h0043, 16'hD00D);
        emit(OP_LTM, 6, 0, 16'hFFFF);
        emit_store(6, 16'h8000, 16'hFFFF);
        emit(OP_MTR, 7, 0, 16'h8000);
        emit_store(7, 16'h0044, 16'h0007);
        emit(OP_LTM, 8, 0, 16'h0002);
        emit_store(8, 16'h8010, 16'h0002);
        emit(OP_LTM, 9, 0, 16'h0001);
        emit_store(9, 16'h8011, 16'h0001);
        emit(OP_MTR, 10, 0, 16'h8010);
        emit(OP_MTR, 11, 0, 16'h8011);
        emit(OP_MTR, 12, 0, 16'h0000);
        emit(OP_MTR, 13, 0, 16'h8002);
        emit_store(10, 16'h0045, 16'h0002);
        emit_store(11, 16'h0046, 16'h0001);
        emit_store(12, 16'h0047, 16'hD00D);
        emit_store(13, 16'h0048, 16'h0000);
        finish_program;
        load_program;
        run_program(400);
        check(control === 3'd7 && rx_route === 2'd2 && tx_owner === 1'b1,
              "Control or route output mismatch");
        pass_test;

        // 7. Адрес вне обеих областей, права доступа, неверный маршрут и короткая ошибка.
        begin_test("ADDRESS AND ACCESS FAULTS, STICKY ERROR AND NO RAM ALIAS");
        reset_top;
        @(negedge clk);
        errors_in = 9'h001;
        sample_edge;
        @(negedge clk);
        errors_in = 9'd0;
        emit(OP_LTM, 1, 0, 16'h55AA);
        emit_store(1, 16'h0000, 16'h55AA);
        emit(OP_LTM, 2, 0, 16'hBEEF);
        emit_store(2, 16'h0400, 16'hBEEF);
        emit(OP_MTR, 3, 0, 16'h0400);
        emit_store(3, 16'h0050, 16'h0000);
        emit_store(2, 16'h8001, 16'hBEEF);
        emit_store(2, 16'h8FFF, 16'hBEEF);
        emit(OP_MTR, 4, 0, 16'h8FFF);
        emit(OP_MTR, 5, 0, 16'h8020);
        emit_store(4, 16'h0051, 16'h0000);
        emit_store(5, 16'h0052, 16'h0000);
        emit(OP_LTM, 6, 0, 16'h0002);
        emit_store(6, 16'h8010, 16'h0002);
        emit(OP_LTM, 6, 0, 16'h0003);
        emit_store(6, 16'h8010, 16'h0003);
        emit(OP_MTR, 7, 0, 16'h8010);
        emit(OP_MTR, 8, 0, 16'h0000);
        emit(OP_MTR, 9, 0, 16'h8002);
        emit(OP_MTR, 10, 0, 16'h8002);
        emit_store(7, 16'h0053, 16'h0002);
        emit_store(8, 16'h0054, 16'h55AA);
        emit_store(9, 16'h0055, 16'h0081);
        emit_store(10, 16'h0056, 16'h0081);
        emit(OP_LTM, 11, 0, 16'h0005);
        emit_store(11, 16'h8000, 16'h0005);
        finish_program;
        load_program;
        run_program(400);
        check(rx_route === 2'd2, "Invalid route changed the saved selection");
        pass_test;

        // 8. Новый запуск CPU сбрасывает PC, но сохраняет RAM и регистры MMIO.
        begin_test("CPU DISABLE AND REPROGRAMMING PRESERVE RAM AND MMIO");
        prepare_program;
        check(control === 3'd5 && rx_route === 2'd2, "CPU disable reset MMIO");
        emit(OP_MTR, 1, 0, 16'h8000);
        emit(OP_MTR, 2, 0, 16'h8002);
        emit(OP_MTR, 3, 0, 16'h8010);
        emit(OP_MTR, 4, 0, 16'h0000);
        emit_store(1, 16'h0060, 16'h0005);
        emit_store(2, 16'h0061, 16'h0081);
        emit_store(3, 16'h0062, 16'h0002);
        emit_store(4, 16'h0063, 16'h55AA);
        finish_program;
        load_program;
        run_program(200);
        pass_test;

        // 9. Каждая запись в 8020 даёт ровно один байт, старшие биты отбрасываются.
        begin_test("CPU TX BYTES ACCEPTED EXACTLY ONCE");
        reset_top;
        expected_tx_count = 2;
        expected_tx[0] = 8'h41;
        expected_tx[1] = 8'hEF;
        emit(OP_LTM, 1, 0, 16'h0041);
        emit_store(1, 16'h8020, 16'h0041);
        emit(OP_LTM, 1, 0, 16'hBEEF);
        emit_store(1, 16'h8020, 16'hBEEF);
        emit(OP_MTR, 2, 0, 16'h8002);
        emit_store(2, 16'h0070, 16'h0000);
        finish_program;
        load_program;
        run_program(200);
        pass_test;

        // 10. Полная очередь блокирует байт и меняет статус, но не останавливает CPU.
        begin_test("FULL CPU TX FIFO REJECTS BYTE AND REPORTS ERROR");
        reset_top;
        cpu_tx_full = 1'b1;
        emit(OP_MTR, 1, 0, 16'h8001);
        emit_store(1, 16'h0071, 16'h010F);
        emit(OP_LTM, 2, 0, 16'h0041);
        emit_store(2, 16'h8020, 16'h0041);
        emit(OP_MTR, 3, 0, 16'h8002);
        emit_store(3, 16'h0072, 16'h0040);
        finish_program;
        load_program;
        run_program(200);
        pass_test;

        // 11. Полные векторы, ожидание результата программой и явное подтверждение.
        begin_test("KEY BLOCK COMMANDS AND RESULT SNAPSHOT UNTIL ACK");
        reset_top;
        expected_key_count = 1;
        expected_block_count = 1;
        for (word_index = 0; word_index < 16; word_index = word_index + 1) begin
            emit(OP_LTM, 1, 0, TEST_KEY[word_index * 16 +: 16]);
            emit_store(1, 16'h8100 + word_index, TEST_KEY[word_index * 16 +: 16]);
        end
        for (word_index = 0; word_index < 8; word_index = word_index + 1) begin
            emit(OP_LTM, 1, 0, TEST_BLOCK[word_index * 16 +: 16]);
            emit_store(1, 16'h8110 + word_index, TEST_BLOCK[word_index * 16 +: 16]);
        end
        emit(OP_LTM, 1, 0, 16'h0001);
        emit_store(1, 16'h8040, 16'h0001);
        emit(OP_LTM, 1, 0, 16'h0002);
        emit_store(1, 16'h8040, 16'h0002);
        emit(OP_LTM, 0, 0, 16'h0000);
        emit(OP_LTM, 3, 0, 16'h0010);
        poll_slot = program_length;
        emit(OP_MTR, 2, 0, 16'h8001);
        emit(OP_AND, 4, 2, 16'd3);
        emit(OP_JMPC, 4, 0, poll_slot);
        for (word_index = 0; word_index < 8; word_index = word_index + 1) begin
            emit(OP_MTR, 5, 0, 16'h8120 + word_index);
            emit_store(5, 16'h0100 + word_index, TEST_RESULT[word_index * 16 +: 16]);
        end
        emit(OP_LTM, 1, 0, 16'h0004);
        emit_store(1, 16'h8040, 16'h0004);
        emit(OP_MTR, 6, 0, 16'h8001);
        emit(OP_MTR, 7, 0, 16'h8120);
        emit(OP_MTR, 8, 0, 16'h8002);
        emit_store(6, 16'h0110, 16'h012F);
        emit_store(7, 16'h0111, 16'h0000);
        emit_store(8, 16'h0112, 16'h0000);
        finish_program;
        load_program;
        fork
            run_program(1200);
            begin : RESULT_DRIVER
                integer elapsed;
                elapsed = 0;
                while (block_seen == 0 && elapsed < 1000) begin
                    sample_edge;
                    elapsed = elapsed + 1;
                end
                check(block_seen == 1, "CPU did not submit the test block");
                send_result(TEST_RESULT);
            end
        join
        check(result_seen == 1 && result_ready === 1'b1,
              "Result repeated or buffer was not released by ACK");
        pass_test;

        // 12. Неготовый адаптер, ACK пустого буфера и неподдерживаемые команды.
        begin_test("BUSY ADAPTER AND INVALID COMMANDS HAVE NO SIDE EFFECTS");
        reset_top;
        key_ready = 1'b0;
        block_ready = 1'b0;
        emit(OP_MTR, 1, 0, 16'h8001);
        emit_store(1, 16'h0120, 16'h0123);
        emit(OP_LTM, 2, 0, 16'h0001);
        emit_store(2, 16'h8040, 16'h0001);
        emit(OP_LTM, 2, 0, 16'h0002);
        emit_store(2, 16'h8040, 16'h0002);
        emit(OP_LTM, 2, 0, 16'h0004);
        emit_store(2, 16'h8040, 16'h0004);
        emit(OP_LTM, 2, 0, 16'h0000);
        emit_store(2, 16'h8040, 16'h0000);
        emit(OP_LTM, 2, 0, 16'h0003);
        emit_store(2, 16'h8040, 16'h0003);
        emit(OP_LTM, 2, 0, 16'h8001);
        emit_store(2, 16'h8040, 16'h8001);
        emit(OP_MTR, 3, 0, 16'h8002);
        emit_store(3, 16'h0121, 16'h0100);
        finish_program;
        load_program;
        run_program(300);
        pass_test;

        // 13. Системный reset отменяет удерживаемый результат и накопленные ошибки.
        begin_test("SYSTEM RESET CLEARS PENDING RESULT AND ERRORS");
        send_result(TEST_RESULT);
        check(result_ready === 1'b0, "Pending result is missing before reset");
        reset_top;
        emit(OP_MTR, 1, 0, 16'h8001);
        emit(OP_MTR, 2, 0, 16'h8002);
        emit(OP_MTR, 3, 0, 16'h8120);
        emit_store(1, 16'h0130, 16'h012F);
        emit_store(2, 16'h0131, 16'h0000);
        emit_store(3, 16'h0132, 16'h0000);
        finish_program;
        load_program;
        run_program(200);
        pass_test;

        // 14. Короткие события сохраняются при выключенном CPU; чтение не очищает их.
        begin_test("EVENT REGISTER READBACK AND WRITE ONE TO CLEAR");
        reset_top;
        @(negedge clk);
        events_in = 3'b101;
        sample_edge;
        @(negedge clk);
        events_in = 0;
        emit(OP_MTR, 1, 0, 16'h8004);
        emit(OP_MTR, 2, 0, 16'h8004);
        emit_store(1, 16'h0140, 16'h0005);
        emit_store(2, 16'h0141, 16'h0005);
        emit(OP_LTM, 3, 0, 16'h0001);
        emit_store(3, 16'h8004, 16'h0001);
        emit(OP_MTR, 4, 0, 16'h8004);
        emit_store(4, 16'h0142, 16'h0004);
        emit(OP_LTM, 3, 0, 16'h0004);
        emit_store(3, 16'h8004, 16'h0004);
        emit(OP_MTR, 4, 0, 16'h8004);
        emit_store(4, 16'h0143, 16'h0000);
        finish_program;
        load_program;
        run_program(300);
        check(fault === 0, "Valid event access raised a fault");
        pass_test;

        // 15. Событие на фронте подтверждения не теряется.
        begin_test("NEW EVENT WINS OVER SIMULTANEOUS CLEAR");
        reset_top;
        emit(OP_LTM, 1, 0, 16'h0001);
        emit_store(1, 16'h8004, 16'h0001);
        emit(OP_MTR, 2, 0, 16'h8004);
        emit_store(2, 16'h0150, 16'h0001);
        emit_store(1, 16'h8004, 16'h0001);
        emit(OP_MTR, 3, 0, 16'h8004);
        emit_store(3, 16'h0151, 16'h0000);
        finish_program;
        load_program;
        fork
            run_program(250);
            begin : EVENT_DRIVER
                integer elapsed;
                elapsed = 0;
                @(negedge clk);
                while (!(DUT.mem_we && DUT.mem_addr_w == 16'h8004) && elapsed < 100) begin
                    @(negedge clk);
                    elapsed = elapsed + 1;
                end
                check(elapsed < 100, "Event acknowledgement was not observed");
                events_in = 3'b001;
                sample_edge;
                @(negedge clk);
                events_in = 0;
            end
        join
        pass_test;

        // 16. Неверный ответ самопроверки не разрешает рабочий ввод.
        begin_test("FIRMWARE SELFTEST FAILURE MESSAGE");
        run_firmware_error(1'b1);

        // 17. Ошибка протокола прерывает ожидание события и выдаёт просьбу сброса.
        begin_test("FIRMWARE PROTOCOL ERROR MESSAGE");
        run_firmware_error(1'b0);

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: CPU_TOP; %0d scenarios; clock=100 MHz", PASSED);
        $finish;
    end

    initial begin
        #500000;
        $display("FAIL: CPU_TOP timeout");
        $finish;
    end

endmodule
