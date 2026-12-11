`timescale 1ns / 1ps

module tb_uart_message_done;

    reg clk;
    reg rst;
    reg byte_accept;
    reg byte_last;
    reg uart_ready;
    wire message_done;

    integer TESTS;
    integer PASSED;

    uart_message_done DUT (
        .clk(clk), .rst(rst), .byte_accept(byte_accept),
        .byte_last(byte_last), .uart_ready(uart_ready), .message_done(message_done)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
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

    task reset_monitor;
        begin
            @(negedge clk);
            rst = 1;
            byte_accept = 0;
            byte_last = 0;
            uart_ready = 1;
            repeat (2) sample_edge;
            check(message_done === 0, "Reset did not clear done");
            @(negedge clk);
            rst = 0;
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        rst = 1;
        byte_accept = 0;
        byte_last = 0;
        uart_ready = 1;

        // 1. Готовность до фактической занятости не означает завершение.
        begin_test("LAST BYTE WAITS FOR BUSY AND PHYSICAL COMPLETION");
        reset_monitor;
        repeat (3) begin
            sample_edge;
            check(message_done === 0, "Idle produced done");
        end
        @(negedge clk);
        byte_accept = 1;
        byte_last = 1;
        sample_edge;
        @(negedge clk);
        byte_accept = 0;
        byte_last = 0;
        repeat (3) begin
            sample_edge;
            check(message_done === 0, "Initial ready finished the message");
        end
        @(negedge clk);
        uart_ready = 0;
        repeat (4) begin
            sample_edge;
            check(message_done === 0, "Busy UART produced done");
        end
        @(negedge clk);
        uart_ready = 1;
        sample_edge;
        check(message_done === 1, "Completed last byte is missing");
        sample_edge;
        check(message_done === 0, "Done was not a single pulse");
        pass_test;

        // 2. Обычный байт и отменённая сбросом передача события не создают.
        begin_test("UNMARKED BYTE AND RESET CANCELLATION");
        reset_monitor;
        byte_accept = 1;
        sample_edge;
        @(negedge clk);
        byte_accept = 0;
        uart_ready = 0;
        repeat (3) sample_edge;
        @(negedge clk);
        uart_ready = 1;
        sample_edge;
        check(message_done === 0, "Unmarked byte produced done");
        @(negedge clk);
        byte_accept = 1;
        byte_last = 1;
        sample_edge;
        @(negedge clk);
        byte_accept = 0;
        uart_ready = 0;
        sample_edge;
        reset_monitor;
        repeat (3) begin
            sample_edge;
            check(message_done === 0, "Reset request reappeared");
        end
        pass_test;

        // 3. Завершение старого байта и приём новой метки могут совпасть.
        begin_test("CONSECUTIVE MARKED BYTES");
        @(negedge clk);
        byte_accept = 1;
        byte_last = 1;
        sample_edge;
        @(negedge clk);
        byte_accept = 0;
        uart_ready = 0;
        sample_edge;
        @(negedge clk);
        uart_ready = 1;
        byte_accept = 1;
        sample_edge;
        check(message_done === 1, "First message completion missing");
        @(negedge clk);
        byte_accept = 0;
        uart_ready = 0;
        repeat (2) begin
            sample_edge;
            check(message_done === 0, "Repeated completion");
        end
        @(negedge clk);
        uart_ready = 1;
        sample_edge;
        check(message_done === 1, "Second message completion missing");
        sample_edge;
        check(message_done === 0, "Second done did not clear");
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: uart_message_done; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #5000;
        $display("FAIL: uart_message_done timeout");
        $finish;
    end

endmodule
