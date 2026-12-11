`timescale 1ns / 1ps

module tb_tx_selector;

    reg clk;
    reg rst;
    reg fault;
    reg tx_select;
    reg [7:0] prog_data;
    reg prog_valid;
    wire prog_ready;
    reg cpu_select;
    reg cpu_write;
    reg [7:0] cpu_data;
    reg cpu_valid;
    wire cpu_ready;
    wire cpu_active;
    reg [7:0] kuz_data;
    reg kuz_valid;
    reg kuz_last;
    wire kuz_ready;
    wire [7:0] TX_DATA;
    wire TX_VALID;
    wire TX_LAST;
    reg TX_READY;

    integer TESTS;
    integer PASSED;

    TX_selector DUT (
        .clk(clk), .rst(rst), .fault(fault),
        .tx_select(tx_select), .prog_data(prog_data), .prog_valid(prog_valid), .prog_ready(prog_ready),
        .cpu_select(cpu_select), .cpu_write(cpu_write), .cpu_data(cpu_data), .cpu_valid(cpu_valid),
        .cpu_ready(cpu_ready), .cpu_active(cpu_active),
        .kuz_data(kuz_data), .kuz_valid(kuz_valid), .kuz_last(kuz_last), .kuz_ready(kuz_ready),
        .TX_DATA(TX_DATA), .TX_VALID(TX_VALID), .TX_LAST(TX_LAST), .TX_READY(TX_READY)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    always @(posedge clk)
        if (!rst)
            check(!((prog_ready && cpu_ready) || (prog_ready && kuz_ready) ||
                    (cpu_ready && kuz_ready)), "Ready was broadcast to several sources");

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

    task sample_edge;
        begin
            @(posedge clk);
            #0.2;
        end
    endtask

    task reset_selector;
        begin
            @(negedge clk);
            rst = 1;
            fault = 0;
            tx_select = 0;
            prog_data = "P";
            prog_valid = 0;
            cpu_select = 0;
            cpu_write = 0;
            cpu_data = "C";
            cpu_valid = 0;
            kuz_data = "A";
            kuz_valid = 0;
            kuz_last = 0;
            TX_READY = 0;
            repeat (2) sample_edge;
            check(TX_VALID === 0 && TX_LAST === 0 && cpu_active === 0, "Reset outputs mismatch");
            @(negedge clk);
            rst = 0;
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        rst = 1;
        fault = 0;
        tx_select = 0;
        prog_data = "P";
        prog_valid = 0;
        cpu_select = 0;
        cpu_write = 0;
        cpu_data = "C";
        cpu_valid = 0;
        kuz_data = "A";
        kuz_valid = 0;
        kuz_last = 0;
        TX_READY = 0;

        // 1. Сообщение Кузнечика не прерывается запросами других источников.
        begin_test("MESSAGE LOCK, PRIORITY AND LAST METADATA");
        reset_selector;
        kuz_valid = 1;
        sample_edge;
        @(negedge clk);
        tx_select = 1;
        prog_valid = 1;
        cpu_select = 1;
        cpu_write = 1;
        cpu_valid = 1;
        sample_edge;
        @(negedge clk);
        cpu_write = 0;
        repeat (2) begin
            sample_edge;
            check(TX_DATA === "A" && TX_VALID === 1 && TX_LAST === 0 &&
                  prog_ready === 0 && cpu_ready === 0, "Message switched under backpressure");
        end
        @(negedge clk);
        TX_READY = 1;
        sample_edge;
        @(negedge clk);
        kuz_valid = 0;
        repeat (2) begin
            sample_edge;
            check(TX_VALID === 0 && prog_ready === 0 && cpu_ready === 0,
                  "Gap inside a message released its owner");
        end
        @(negedge clk);
        kuz_data = 8'h0A;
        kuz_last = 1;
        kuz_valid = 1;
        #0.1;
        check(TX_LAST === 1 && kuz_ready === 1, "Last marker was not forwarded");
        sample_edge;
        @(negedge clk);
        kuz_valid = 0;
        kuz_last = 0;
        sample_edge;
        check(TX_DATA === "P" && TX_VALID === 1 && TX_LAST === 0 && prog_ready === 1,
              "Programmer did not get boundary priority");
        sample_edge;
        @(negedge clk);
        tx_select = 0;
        prog_valid = 0;
        sample_edge;
        sample_edge;
        check(cpu_active === 1 && TX_DATA === "C" && TX_LAST === 0,
              "CPU was not selected after programmer");
        sample_edge;
        @(negedge clk);
        cpu_valid = 0;
        cpu_select = 0;
        sample_edge;
        check(cpu_active === 0, "CPU channel did not release");
        pass_test;

        // 2. Отсутствие read_valid ещё не означает, что FIFO CPU действительно пуст.
        begin_test("CPU PENDING BYTE SURVIVES PREFETCH GAP");
        reset_selector;
        cpu_select = 1;
        cpu_write = 1;
        sample_edge;
        @(negedge clk);
        cpu_write = 0;
        cpu_select = 0;
        repeat (3) begin
            sample_edge;
            check(cpu_active === 1 && TX_VALID === 0, "CPU byte lost before FIFO prefetch");
        end
        @(negedge clk);
        cpu_valid = 1;
        cpu_data = "E";
        TX_READY = 1;
        #0.1;
        check(TX_VALID === 1 && TX_DATA === "E" && cpu_ready === 1, "Pending byte was not routed");
        sample_edge;
        @(negedge clk);
        cpu_valid = 0;
        sample_edge;
        check(cpu_active === 0, "Drained CPU message remained locked");
        pass_test;

        // 3. Ошибка отменяет незавершённый поток, но сохраняет канал сообщений CPU.
        begin_test("FAULT RELEASES UNTERMINATED KUZ STREAM");
        reset_selector;
        kuz_valid = 1;
        sample_edge;
        @(negedge clk);
        fault = 1;
        cpu_select = 1;
        cpu_write = 1;
        sample_edge;
        @(negedge clk);
        cpu_write = 0;
        cpu_valid = 1;
        TX_READY = 1;
        sample_edge;
        check(cpu_active === 1 && cpu_ready === 1 && kuz_ready === 0, "Fault blocked the CPU error channel");
        sample_edge;
        @(negedge clk);
        cpu_valid = 0;
        cpu_select = 0;
        sample_edge;
        repeat (3) begin
            sample_edge;
            check(TX_VALID === 0 && kuz_ready === 0, "Faulted stream was selected again");
        end
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: TX_selector; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #5000;
        $display("FAIL: TX_selector timeout");
        $finish;
    end

endmodule
