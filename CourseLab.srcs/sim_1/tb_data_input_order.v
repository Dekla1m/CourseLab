`timescale 1ns / 1ps

module tb_data_input_order;

    reg clk;
    reg rst;
    reg [9:0] TX_DATA;
    reg TX_VALID;
    wire TX_READY;
    reg packet_accept;
    wire [127:0] packet;
    wire packet_valid;
    wire packet_noerr;
    wire packet_last;

    reg [127:0] expected_data [0:7];
    reg expected_ok [0:7];
    reg expected_last [0:7];
    integer expected_count;
    integer received_count;
    integer TESTS;
    integer PASSED;
    integer i;

    reg blocked;
    reg [127:0] held_data;
    reg held_ok;
    reg held_last;

    Data_input_order DUT (
        .clk(clk), .rst(rst), .TX_DATA(TX_DATA), .TX_VALID(TX_VALID),
        .TX_READY(TX_READY), .packet_accept(packet_accept), .packet(packet),
        .packet_valid(packet_valid), .packet_noerr(packet_noerr), .packet_last(packet_last)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    task check;
        input condition;
        input [8*120-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL: TEST %0d: %0s", TESTS, message);
                $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
                $finish;
            end
        end
    endtask

    task sample_edge;
        begin
            @(posedge clk);
            #0.2;
        end
    endtask

    task reset_formatter;
        begin
            @(negedge clk);
            rst = 1;
            TX_VALID = 0;
            TX_DATA = 0;
            packet_accept = 0;
            repeat (2) sample_edge;
            check(packet_valid === 0 && TX_READY === 0, "Reset outputs mismatch");
            expected_count = 0;
            received_count = 0;
            @(negedge clk);
            rst = 0;
            packet_accept = 1;
            sample_edge;
            check(TX_READY === 1, "Input did not reopen after reset");
        end
    endtask

    task begin_test;
        input [8*100-1:0] name;
        begin
            TESTS = TESTS + 1;
            $display("\nTEST %0d: %0s", TESTS, name);
            reset_formatter;
        end
    endtask

    // Эталон задаётся до отправки байтов; сравнение выполняется только при приёме блока.
    task expect_packet;
        input [127:0] value;
        input ok;
        input last;
        begin
            check(expected_count < 8, "Expected packet queue overflow");
            expected_data[expected_count] = value;
            expected_ok[expected_count] = ok;
            expected_last[expected_count] = last;
            expected_count = expected_count + 1;
        end
    endtask

    // Источник удерживает байт и valid до ready. Изменения входа идут на спаде clk.
    task send_byte;
        input [9:0] value;
        integer elapsed;
        begin
            @(negedge clk);
            TX_DATA = value;
            TX_VALID = 1;
            elapsed = 0;
            while (TX_READY !== 1 && elapsed < 100) begin
                @(negedge clk);
                elapsed = elapsed + 1;
            end
            check(TX_READY === 1, "Input handshake timeout");
            sample_edge;
            $display("INPUT byte=%03h", value);
            @(negedge clk);
            TX_VALID = 0;
        end
    endtask

    task send_text;
        input [8*96-1:0] text;
        input integer length;
        integer position;
        begin
            for (position = length-1; position >= 0; position = position-1)
                send_byte({2'b00, text[position*8 +: 8]});
        end
    endtask

    task end_message;
        begin
            send_byte(10'h00D);
            send_byte(10'h00A);
        end
    endtask

    task hold_packet;
        integer elapsed;
        begin
            elapsed = 0;
            while (packet_valid !== 1 && elapsed < 30) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(packet_valid === 1, "Output timeout while blocked");
            repeat (4) begin
                sample_edge;
                check(packet_valid === 1 && TX_READY === 0, "Blocked packet was lost or input reopened");
            end
        end
    endtask

    task pass_test;
        integer elapsed;
        begin
            elapsed = 0;
            while (received_count < expected_count && elapsed < 100) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(received_count == expected_count, "Missing output packet");
            repeat (4) sample_edge;
            check(packet_valid === 0 && TX_READY === 1, "Extra result or input did not reopen");
            PASSED = PASSED + 1;
            $display("TEST %0d: PASS; packets=%0d", TESTS, received_count);
        end
    endtask

    // Проверяется выдача ровно одного экземпляра каждого блока и удержание всех его полей.
    always @(posedge clk) begin
        if (rst)
            blocked = 0;
        else begin
            if (blocked)
                check(packet_valid === 1 && packet === held_data &&
                      packet_noerr === held_ok && packet_last === held_last,
                      "Output changed before acknowledgement");
            if (packet_valid && packet_accept) begin
                check(received_count < expected_count, "Unexpected or duplicate packet");
                $display("OUTPUT expected=%032h actual=%032h ok=%b last=%b",
                         expected_data[received_count], packet, packet_noerr, packet_last);
                check(packet === expected_data[received_count], "Packet data/order mismatch");
                check(packet_noerr === expected_ok[received_count], "Wrong error flag");
                check(packet_last === expected_last[received_count], "Wrong last flag");
                received_count = received_count + 1;
            end
            blocked = packet_valid && !packet_accept;
            held_data = packet;
            held_ok = packet_noerr;
            held_last = packet_last;
        end
    end

    initial begin
        TESTS = 0;
        PASSED = 0;
        expected_count = 0;
        received_count = 0;
        blocked = 0;
        rst = 1;
        TX_DATA = 0;
        TX_VALID = 0;
        packet_accept = 0;

        // 1. Десять байтов текста дополняются 80 и пятью нулевыми байтами.
        begin_test("HELLO FPGA PADDING");
        expect_packet(128'h68656C6C6F2046504741800000000000, 1, 1);
        send_text("hello FPGA", 10);
        end_message;
        pass_test;

        // 2. Пустое сообщение образует один полный блок дополнения.
        begin_test("EMPTY MESSAGE");
        expect_packet(128'h80000000000000000000000000000000, 1, 1);
        end_message;
        pass_test;

        // 3. При длине 15 байт в блоке остаётся место только для 80.
        begin_test("FIFTEEN BYTES");
        expect_packet(128'h4142434445464748494A4B4C4D4E4F80, 1, 1);
        send_text("ABCDEFGHIJKLMNO", 15);
        end_message;
        pass_test;

        // 4. Для целой длины добавляется отдельный блок, а первый не помечается last.
        begin_test("SIXTEEN BYTES AND EXTRA PADDING BLOCK");
        expect_packet(128'h4142434445464748494A4B4C4D4E4F50, 1, 0);
        expect_packet(128'h80000000000000000000000000000000, 1, 1);
        send_text("ABCDEFGHIJKLMNOP", 16);
        end_message;
        pass_test;

        // 5. Источник выставляет следующий байт до освобождения занятого выхода.
        begin_test("SEVENTEEN BYTES AND OUTPUT BACKPRESSURE");
        expect_packet(128'h4142434445464748494A4B4C4D4E4F50, 1, 0);
        expect_packet(128'h51800000000000000000000000000000, 1, 1);
        packet_accept = 0;
        send_text("ABCDEFGHIJKLMNOP", 16);
        hold_packet;
        @(negedge clk);
        TX_DATA = 10'h051;
        TX_VALID = 1;
        repeat (3) sample_edge;
        check(TX_READY === 0 && received_count == 0, "Waiting byte consumed before output ACK");
        @(negedge clk);
        packet_accept = 1;
        sample_edge;
        sample_edge;
        @(negedge clk);
        TX_VALID = 0;
        end_message;
        pass_test;

        // 6. CR без следующего LF является данными даже на границе блока.
        begin_test("CR FOLLOWED BY DATA AT BLOCK BOUNDARY");
        expect_packet(128'h4141414141414141414141414141410D, 1, 0);
        expect_packet(128'h42800000000000000000000000000000, 1, 1);
        send_text("AAAAAAAAAAAAAAA", 15);
        send_byte(10'h00D);
        send_byte(10'h042);
        end_message;
        pass_test;

        // 7. В CR CR LF первый CR остаётся в тексте, последняя пара завершает сообщение.
        begin_test("REPEATED CR AT BLOCK BOUNDARY");
        expect_packet(128'h4141414141414141414141414141410D, 1, 0);
        expect_packet(128'h80000000000000000000000000000000, 1, 1);
        send_text("AAAAAAAAAAAAAAA", 15);
        send_byte(10'h00D);
        end_message;
        pass_test;

        // 8. Оба флага UART портят всё сообщение; следующее сообщение снова корректно.
        begin_test("UART ERRORS STICK UNTIL LAST AND NEXT MESSAGE RECOVERS");
        expect_packet(128'h41424242424242424242424242424242, 0, 0);
        expect_packet(128'h80000000000000000000000000000000, 0, 1);
        expect_packet(128'h48800000000000000000000000000000, 0, 1);
        expect_packet(128'h48698000000000000000000000000000, 1, 1);
        send_byte(10'h141);
        send_text("BBBBBBBBBBBBBBB", 15);
        end_message;
        send_byte(10'h248);
        end_message;
        send_text("Hi", 2);
        end_message;
        pass_test;

        // 9. Пауза valid не добавляет байты; незавершённое сообщение не выдаётся заранее.
        begin_test("INPUT GAP AND MISSING TERMINATOR");
        expect_packet(128'h48698000000000000000000000000000, 1, 1);
        send_byte(10'h048);
        @(negedge clk);
        TX_DATA = 10'h3FF;
        repeat (5) sample_edge;
        check(packet_valid === 0 && received_count == 0, "Partial input was emitted without CRLF");
        send_byte(10'h069);
        end_message;
        pass_test;

        // 10. Reset отменяет как неполный ввод, так и готовый непринятый блок.
        begin_test("RESET CANCELS PARTIAL INPUT AND HELD OUTPUT");
        send_text("old", 3);
        reset_formatter;
        packet_accept = 0;
        expect_packet(128'h48698000000000000000000000000000, 1, 1);
        send_text("Hi", 2);
        end_message;
        hold_packet;
        reset_formatter;
        expect_packet(128'h4E800000000000000000000000000000, 1, 1);
        send_byte(10'h04E);
        end_message;
        pass_test;

        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: Data_input_order; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: Data_input_order timeout");
        $finish;
    end

endmodule
