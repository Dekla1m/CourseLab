`timescale 1ns / 1ps

module tb_data_input_order_dec;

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

    Data_input_order_dec DUT (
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

        // 1. Полный блок HEX выдаётся только после CRLF, без дополнения.
        begin_test("UPPERCASE HEX BLOCK AND WAIT FOR CRLF");
        expect_packet(128'h7F679D90BEBC24305A468D42B9D4EDCD, 1, 1);
        send_text("7F679D90BEBC24305A468D42B9D4EDCD", 32);
        repeat (5) sample_edge;
        check(packet_valid === 0, "Last block was emitted before CRLF");
        end_message;
        pass_test;

        // 2. Строчные a...f дают тот же порядок байтов.
        begin_test("LOWERCASE HEX");
        expect_packet(128'h7F679D90BEBC24305A468D42B9D4EDCD, 1, 1);
        send_text("7f679d90bebc24305a468d42b9d4edcd", 32);
        end_message;
        pass_test;

        // 3. Первая цифра следующего блока переживает остановку выхода.
        begin_test("TWO BLOCKS AND HELD LOOKAHEAD DIGIT");
        expect_packet(128'h00112233445566778899AABBCCDDEEFF, 1, 0);
        expect_packet(128'hF0000000000000000000000000000000, 1, 1);
        packet_accept = 0;
        send_text("00112233445566778899AABBCCDDEEFF", 32);
        send_byte(10'h046);
        hold_packet;
        @(negedge clk);
        TX_DATA = 10'h030;
        TX_VALID = 1;
        repeat (3) sample_edge;
        check(TX_READY === 0 && received_count == 0, "Lookahead accepted twice during output hold");
        @(negedge clk);
        packet_accept = 1;
        sample_edge;
        sample_edge;
        @(negedge clk);
        TX_VALID = 0;
        send_text("000000000000000000000000000000", 30);
        end_message;
        pass_test;

        // 4. Пустое сообщение отвергается флагом noerr=0.
        begin_test("EMPTY CIPHERTEXT IS INVALID");
        expect_packet(128'd0, 0, 1);
        end_message;
        pass_test;

        // 5. Нечётные 31 цифра не превращаются в допустимый блок.
        begin_test("THIRTY ONE HEX DIGITS IS INVALID");
        expect_packet(128'h01111111111111111111111111111111, 0, 1);
        send_text("1111111111111111111111111111111", 31);
        end_message;
        pass_test;

        // 6. После полного блока незаконченный хвост помечается ошибочным.
        begin_test("THIRTY THREE HEX DIGITS IS INVALID");
        expect_packet(128'd0, 1, 0);
        expect_packet(128'hA, 0, 1);
        send_text("00000000000000000000000000000000A", 33);
        end_message;
        pass_test;

        // 7. Ошибка цифры в продолжении относится к следующему и последним блокам.
        begin_test("INVALID LOOKAHEAD HEX DIGIT AND RECOVERY");
        expect_packet(128'd0, 1, 0);
        expect_packet(128'd0, 0, 1);
        expect_packet(128'h7F679D90BEBC24305A468D42B9D4EDCD, 1, 1);
        send_text("00000000000000000000000000000000G0000000000000000000000000000000", 64);
        end_message;
        send_text("7F679D90BEBC24305A468D42B9D4EDCD", 32);
        end_message;
        pass_test;

        // 8. Ошибочный символ после CR не завершает сообщение; LF выдаёт noerr=0.
        begin_test("WRONG CHARACTER AFTER CR");
        expect_packet(128'd0, 0, 1);
        send_text("00000000000000000000000000000000", 32);
        send_byte(10'h00D);
        send_byte(10'h058);
        repeat (4) sample_edge;
        check(packet_valid === 0, "Wrong terminator was accepted as LF");
        send_byte(10'h00A);
        pass_test;

        // 9. Ошибка UART на цифре и на LF должна отражаться в признаке блока.
        begin_test("UART ERROR FLAGS ON DIGIT AND LF");
        expect_packet(128'd0, 0, 1);
        expect_packet(128'd0, 0, 1);
        send_byte(10'h130);
        send_text("0000000000000000000000000000000", 31);
        end_message;
        send_text("00000000000000000000000000000000", 32);
        send_byte(10'h00D);
        send_byte(10'h20A);
        pass_test;

        // 10. Reset отменяет неполный HEX и непринятый готовый результат.
        begin_test("RESET CANCELS PARTIAL HEX AND HELD OUTPUT");
        send_text("ABC", 3);
        reset_formatter;
        packet_accept = 0;
        expect_packet(128'd0, 1, 1);
        send_text("00000000000000000000000000000000", 32);
        end_message;
        hold_packet;
        reset_formatter;
        expect_packet(128'h7F679D90BEBC24305A468D42B9D4EDCD, 1, 1);
        send_text("7F679D90BEBC24305A468D42B9D4EDCD", 32);
        end_message;
        pass_test;

        // 11. Целое число байтов 15 и 17 также не образует допустимый хвост DEC.
        begin_test("FIFTEEN AND SEVENTEEN CIPHERTEXT BYTES ARE INVALID");
        expect_packet(128'd0, 0, 1);
        expect_packet(128'd0, 1, 0);
        expect_packet(128'd0, 0, 1);
        send_text("000000000000000000000000000000", 30);
        end_message;
        send_text("0000000000000000000000000000000000", 34);
        end_message;
        pass_test;

        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: Data_input_order_dec; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: Data_input_order_dec timeout");
        $finish;
    end

endmodule
