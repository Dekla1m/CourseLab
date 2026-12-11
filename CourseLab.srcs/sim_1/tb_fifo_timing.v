`timescale 1ns / 1ps

// Один DUT. Оба такта работают во время сброса, как в system_TOP.
// Старый tb_fifo.v проверяет также асинхронное обнуление выхода без тактов;
// этот контракт не относится к текущему синхронному тракту BRAM.
module tb_fifo_timing #(
    parameter WIDTH = 260,
    parameter DEPTH = 16
);

    reg clk_write;
    reg clk_read;
    reg reset;
    reg [WIDTH-1:0] data_in;
    reg write_enable;
    wire full;
    reg read_ready;
    wire [WIDTH-1:0] data_out;
    wire read_valid;
    wire empty;

    reg [WIDTH-1:0] expected [0:8*DEPTH+63];
    reg [WIDTH-1:0] held_word;
    integer head;
    integer tail;
    integer TESTS;
    integer PASSED;
    integer i;
    integer j;
    integer old_tail;

    FIFO #(.WORD_SIZE(WIDTH), .FIFO_DEPTH(DEPTH)) dut (
        .reset(reset), .clk_in_write(clk_write), .data_in(data_in),
        .write_enable(write_enable), .full(full), .clk_in_read(clk_read),
        .read_ready(read_ready), .data_out(data_out), .read_valid(read_valid), .empty(empty)
    );

    initial begin
        clk_write = 1'b0;
        forever #5 clk_write = ~clk_write;
    end

    initial begin
        clk_read = 1'b0;
        #1;
        forever #2.5 clk_read = ~clk_read;
    end

    always @(posedge reset) begin
        head = 0;
        tail = 0;
    end

    always @(posedge clk_write)
        if (!reset && !dut.wr_reset && write_enable && !full) begin
            expected[tail] = data_in;
            tail = tail + 1;
        end

    always @(posedge clk_read)
        if (!reset && !dut.rd_reset && read_valid && read_ready) begin
            if (head >= tail || data_out !== expected[head]) begin
                $display("FAIL: FIFO order/data head=%0d tail=%0d", head, tail);
                $finish;
            end
            head = head + 1;
        end

    function [WIDTH-1:0] word_pattern;
        input integer number;
        integer bit_index;
        begin
            for (bit_index = 0; bit_index < WIDTH; bit_index = bit_index + 1)
                word_pattern[bit_index] = ((number >> (bit_index % 16)) ^ (bit_index >> 1)) & 1;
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
            PASSED = PASSED + 1;
            $display("TEST %0d: PASS", TESTS);
        end
    endtask

    task reset_fifo;
        begin
            @(negedge clk_write);
            reset = 1'b1;
            write_enable = 1'b0;
            read_ready = 1'b0;
            repeat (6) @(negedge clk_write);
            check(full === 1 && read_valid === 0 && data_out === 0,
                  "Synchronous reset did not close the interface");
            reset = 1'b0;
            repeat (6) @(negedge clk_write);
            check(full === 0 && empty === 1 && read_valid === 0,
                  "FIFO did not recover after reset");
        end
    endtask

    task put;
        input [WIDTH-1:0] value;
        integer count;
        begin
            @(negedge clk_write);
            count = 0;
            while (full !== 1'b0 && count < 1000) begin
                @(negedge clk_write);
                count = count + 1;
            end
            check(full === 0, "Write input timeout");
            data_in = value;
            write_enable = 1'b1;
            @(negedge clk_write);
            write_enable = 1'b0;
        end
    endtask

    task drain;
        integer count;
        begin
            @(negedge clk_read);
            read_ready = 1'b1;
            count = 0;
            while ((head != tail || empty !== 1'b1) && count < 10000) begin
                @(negedge clk_read);
                count = count + 1;
            end
            check(head == tail && empty === 1 && read_valid === 0,
                  "FIFO did not drain");
            read_ready = 1'b0;
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        head = 0;
        tail = 0;
        reset = 1'b0;
        data_in = 0;
        write_enable = 1'b0;
        read_ready = 1'b0;

        // 1. Предвыборка без ready и удержание головы при остановке потребителя.
        begin_test("RESET, PREFETCH AND HOLD");
        reset_fifo;
        put(word_pattern(1));
        repeat (8) @(negedge clk_read);
        check(read_valid === 1 && data_out === word_pattern(1), "Wrong prefetched word");
        held_word = data_out;
        repeat (3) begin
            @(negedge clk_read);
            check(read_valid === 1 && data_out === held_word, "Stalled head changed");
        end
        drain;
        pass_test;

        // 2. Полная ёмкость, запрет лишней записи и выход из full.
        begin_test("EXACT CAPACITY AND BLOCKED WRITES");
        for (i = 0; i < DEPTH; i = i + 1) put(word_pattern(20+i));
        check(full === 1, "Full flag missing at exact depth");
        old_tail = tail;
        @(negedge clk_write);
        write_enable = 1'b1;
        data_in = {WIDTH{1'b1}};
        repeat (3) @(negedge clk_write);
        write_enable = 1'b0;
        check(tail == old_tail, "Full FIFO accepted an extra word");
        drain;
        repeat (5) @(negedge clk_write);
        check(full === 0, "Full flag did not clear");
        pass_test;

        // 3. Два перехода через конец кольцевого адреса.
        begin_test("POINTER WRAPAROUND");
        for (j = 0; j < 2; j = j + 1) begin
            for (i = 0; i < DEPTH; i = i + 1) put(word_pattern(100+j*DEPTH+i));
            drain;
        end
        pass_test;

        // 4. Чтение следующих голов на фоне появления новых слов.
        begin_test("SIMULTANEOUS WRITE AND READ");
        fork
            begin
                for (i = 0; i < 3; i = i + 1) put(word_pattern(200+i));
            end
            begin
                @(negedge clk_read);
                read_ready = 1'b1;
            end
        join
        drain;
        pass_test;

        // 5. Сброс отменяет непрочитанную голову, затем очередь принимает новые слова.
        begin_test("RESET CANCELS A PENDING HEAD");
        put(word_pattern(300));
        reset_fifo;
        put(word_pattern(301));
        drain;
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: FIFO timing contract; width=%0d depth=%0d", WIDTH, DEPTH);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: FIFO timing test timeout");
        $finish;
    end

endmodule
