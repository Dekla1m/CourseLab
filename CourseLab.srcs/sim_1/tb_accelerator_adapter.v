`timescale 1ns / 1ps

// Один DUT с настоящими FIFO, загрузчиком ключей и вычислителем.
module tb_accelerator_adapter;

    localparam [255:0] RFC_KEY = 256'h8899aabbccddeeff0011223344556677fedcba98765432100123456789abcdef;
    localparam [127:0] PLAIN = 128'h1122334455667700ffeeddccbbaa9988;
    localparam [127:0] CIPHER = 128'h7f679d90bebc24305a468d42b9d4edcd;
    localparam [127:0] ZERO_CIPHER = 128'h98cc6b54dbcf7bd2f0800c1fab0677ef;

    reg clk_sys;
    reg clk_core;
    reg rst_sys;
    reg rst_core;
    reg fault;
    reg [2:0] control;
    reg uart_done;
    reg [255:0] cpu_key;
    reg cpu_key_valid;
    wire cpu_key_ready;
    reg [127:0] cpu_block;
    reg cpu_block_valid;
    wire cpu_block_ready;
    wire [127:0] cpu_result;
    wire cpu_result_valid;
    reg cpu_result_ready;
    reg [255:0] work_key;
    reg work_key_valid;
    wire work_key_ready;
    reg [127:0] work_block;
    reg work_block_valid;
    reg work_block_last;
    wire work_block_ready;
    wire [127:0] work_result;
    wire work_result_valid;
    wire work_result_last;
    reg work_result_ready;
    wire key_applied;
    wire data_accepted;
    wire busy;
    wire keys_ready;
    wire mode_dec;
    wire work_pending;
    wire overflow;

    integer TESTS;
    integer PASSED;
    integer applied_count;
    integer expected_applied;
    integer elapsed;

    accelerator_adapter dut (
        .clk_sys(clk_sys), .clk_core(clk_core), .rst_sys(rst_sys), .rst_core(rst_core),
        .fault(fault), .control(control), .uart_done(uart_done),
        .cpu_key(cpu_key), .cpu_key_valid(cpu_key_valid), .cpu_key_ready(cpu_key_ready),
        .cpu_block(cpu_block), .cpu_block_valid(cpu_block_valid), .cpu_block_ready(cpu_block_ready),
        .cpu_result(cpu_result), .cpu_result_valid(cpu_result_valid), .cpu_result_ready(cpu_result_ready),
        .work_key(work_key), .work_key_valid(work_key_valid), .work_key_ready(work_key_ready),
        .work_block(work_block), .work_block_valid(work_block_valid), .work_block_last(work_block_last),
        .work_block_ready(work_block_ready), .work_result(work_result),
        .work_result_valid(work_result_valid), .work_result_last(work_result_last),
        .work_result_ready(work_result_ready), .key_applied(key_applied),
        .data_accepted(data_accepted), .busy(busy), .keys_ready(keys_ready),
        .mode_dec(mode_dec), .work_pending(work_pending), .overflow(overflow)
    );

    initial begin
        clk_sys = 1'b0;
        forever #5 clk_sys = ~clk_sys;
    end

    initial begin
        clk_core = 1'b0;
        forever #2.5 clk_core = ~clk_core;
    end

    always @(posedge clk_sys)
        if (!rst_sys && key_applied)
            applied_count = applied_count + 1;

    // Проверяем запрет замены ключа в работающем сообщении на реальном допуске.
    always @(posedge clk_core)
        if (!rst_core && dut.key_issue && dut.core_busy) begin
            $display("FAIL: key admitted while the core is busy");
            $finish;
        end

    task begin_test;
        input [8*100-1:0] name;
        begin
            TESTS = TESTS + 1;
            $display("\nTEST %0d: %0s", TESTS, name);
        end
    endtask

    task check;
        input condition;
        input [8*120-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL: TEST %0d: %0s", TESTS, message);
                $finish;
            end
        end
    endtask

    task pass_test;
        begin
            check(overflow === 0, "Unexpected FIFO overflow");
            PASSED = PASSED + 1;
            $display("TEST %0d: PASS", TESTS);
        end
    endtask

    task sample_edge;
        begin
            @(posedge clk_sys);
            #0.2;
        end
    endtask

    task wait_key_applied;
        input integer expected;
        integer count;
        begin
            count = 0;
            while (applied_count < expected && count < 2000) begin
                sample_edge;
                count = count + 1;
            end
            check(applied_count == expected, "Key apply timeout or duplicate event");
        end
    endtask

    task send_cpu_key;
        input [255:0] value;
        integer count;
        begin
            @(negedge clk_sys);
            cpu_key = value;
            cpu_key_valid = 1'b1;
            count = 0;
            while (cpu_key_ready !== 1'b1 && count < 2000) begin
                @(negedge clk_sys);
                count = count + 1;
            end
            check(cpu_key_ready === 1, "CPU key input timeout");
            sample_edge;
            @(negedge clk_sys);
            cpu_key_valid = 1'b0;
            cpu_key = ~value;
        end
    endtask

    task send_cpu_block;
        input [127:0] value;
        integer count;
        begin
            @(negedge clk_sys);
            cpu_block = value;
            cpu_block_valid = 1'b1;
            count = 0;
            while (cpu_block_ready !== 1'b1 && count < 2000) begin
                @(negedge clk_sys);
                count = count + 1;
            end
            check(cpu_block_ready === 1, "CPU block input timeout");
            sample_edge;
            @(negedge clk_sys);
            cpu_block_valid = 1'b0;
            cpu_block = ~value;
        end
    endtask

    task consume_cpu_result;
        input [127:0] expected;
        integer count;
        begin
            count = 0;
            while (cpu_result_valid !== 1'b1 && count < 2000) begin
                sample_edge;
                count = count + 1;
            end
            check(cpu_result_valid === 1 && cpu_result === expected,
                  "Wrong CPU result or timeout");
            repeat (2) begin
                sample_edge;
                check(cpu_result_valid === 1 && cpu_result === expected,
                      "CPU result was not held under backpressure");
            end
            @(negedge clk_sys);
            cpu_result_ready = 1'b1;
            sample_edge;
            @(negedge clk_sys);
            cpu_result_ready = 1'b0;
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        applied_count = 0;
        rst_sys = 1'b1;
        rst_core = 1'b1;
        fault = 1'b0;
        control = 3'b100;
        uart_done = 1'b0;
        cpu_key = 256'd0;
        cpu_key_valid = 1'b0;
        cpu_block = 128'd0;
        cpu_block_valid = 1'b0;
        cpu_result_ready = 1'b0;
        work_key = 256'd0;
        work_key_valid = 1'b0;
        work_block = 128'd0;
        work_block_valid = 1'b0;
        work_block_last = 1'b1;
        work_result_ready = 1'b0;
        repeat (5) sample_edge;
        @(negedge clk_sys);
        rst_sys = 1'b0;
        rst_core = 1'b0;

        // 1. Настоящий расчёт ключей, подтверждение банка и шифрование через FIFO.
        begin_test("CPU KEY APPLY AND ENCRYPTION");
        send_cpu_key(RFC_KEY);
        wait_key_applied(1);
        send_cpu_block(PLAIN);
        consume_cpu_result(CIPHER);
        pass_test;

        // 2. Следующий ключ ставится в очередь во время расчёта старым ключом.
        begin_test("QUEUED KEY WAITS FOR BUSY AND DOES NOT CORRUPT OLD RESULT");
        send_cpu_block(PLAIN);
        elapsed = 0;
        while (busy !== 1'b1 && elapsed < 100) begin
            sample_edge;
            elapsed = elapsed + 1;
        end
        check(busy === 1, "The block did not start");
        send_cpu_key(256'd0);
        // Подтверждение ключа стоит в RESULTS после результата предыдущего блока.
        consume_cpu_result(CIPHER);
        wait_key_applied(2);
        send_cpu_block(128'd0);
        consume_cpu_result(ZERO_CIPHER);
        pass_test;

        // 3. CONFIG переключает режим, сохраняя установленный набор ключей.
        begin_test("CPU DECRYPTION AFTER CONFIG");
        @(negedge clk_sys);
        control = 3'b110;
        send_cpu_block(ZERO_CIPHER);
        consume_cpu_result(128'd0);
        check(mode_dec === 1, "Decryption mode was not applied");
        pass_test;

        // 4. Рабочий источник получает собственный результат и последний блок.
        begin_test("WORK SOURCE KEY APPLY AND RESULT ROUTING");
        @(negedge clk_sys);
        control = 3'b001;
        work_key = RFC_KEY;
        work_key_valid = 1'b1;
        elapsed = 0;
        while (work_key_ready !== 1'b1 && elapsed < 2000) begin
            @(negedge clk_sys);
            elapsed = elapsed + 1;
        end
        check(work_key_ready === 1, "Work key input timeout");
        sample_edge;
        @(negedge clk_sys);
        work_key_valid = 1'b0;
        wait_key_applied(3);
        @(negedge clk_sys);
        work_block = PLAIN;
        work_block_valid = 1'b1;
        elapsed = 0;
        while (work_block_ready !== 1'b1 && elapsed < 2000) begin
            @(negedge clk_sys);
            elapsed = elapsed + 1;
        end
        check(work_block_ready === 1, "Work block input timeout");
        sample_edge;
        @(negedge clk_sys);
        work_block_valid = 1'b0;
        elapsed = 0;
        while (work_result_valid !== 1'b1 && elapsed < 2000) begin
            sample_edge;
            elapsed = elapsed + 1;
        end
        check(work_result_valid === 1 && work_result === CIPHER &&
              work_result_last === 1 && cpu_result_valid === 0,
              "Wrong work result, source or last flag");
        @(negedge clk_sys);
        work_result_ready = 1'b1;
        sample_edge;
        @(negedge clk_sys);
        work_result_ready = 1'b0;
        uart_done = 1'b1;
        sample_edge;
        @(negedge clk_sys);
        uart_done = 1'b0;
        check(work_pending === 0 && applied_count == 3, "Wrong completion state");
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: accelerator_adapter; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #200000;
        $display("FAIL: accelerator_adapter timeout");
        $finish;
    end

endmodule
