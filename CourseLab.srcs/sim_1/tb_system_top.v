`timescale 1ns / 1ps

module tb_system_top;

    localparam TEST_BAUD = 6250000;
    localparam BIT_NS = 160;
    localparam RELOAD_LENGTH = 895;
    localparam [511:0] KEY_TEXT =
        "8899AABBCCDDEEFF0011223344556677FEDCBA98765432100123456789ABCDEF";
    localparam [255:0] CIPHER_TEXT = "15791B7A77614170684F77AFAEFD1234";
    localparam [255:0] PLAIN_TEXT = "71727374757680000000000000000000";

    reg CLK;
    reg SYS_NRST;
    reg UART_RXD;
    wire UART_TXD;
    reg BTN_PROG;
    reg BTN_MODE;
    reg BTN_KEY;

    integer TESTS;
    integer PASSED;
    integer received;
    integer cursor;
    integer scan_end;
    integer index;
    integer byte_index;
    integer selftest_results;
    reg reload_monitor;
    reg [19:0] prefix_seen;
    reg [7:0] terminal [0:4095];
    reg [31:0] reload_words [0:1023];
    reg [7:0] observed_byte;
    reg observed_parity;
    integer rx_bit;

    // Единственный DUT включает настоящий CPU, PLL, UART и ускоритель.
    system_TOP #(
        .BAUDRATE(TEST_BAUD), .PROG_INIT_FILE("prog.mem"), .PROGRAM_PRELOADED(1'b1),
        .BUTTON_DIV(2), .BUTTON_FILTER_WIDTH(2)
    ) DUT (
        .CLK(CLK), .SYS_NRST(SYS_NRST), .UART_RXD(UART_RXD), .UART_TXD(UART_TXD),
        .BTN_PROG(BTN_PROG), .BTN_MODE(BTN_MODE), .BTN_KEY(BTN_KEY)
    );

    initial begin
        CLK = 0;
        forever #5 CLK = ~CLK;
    end

    task check;
        input condition;
        input [8*120-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("\nFAIL: TEST %0d: %0s", TESTS, message);
                $finish;
            end
        end
    endtask

    task begin_test;
        input [8*100-1:0] name;
        begin
            TESTS = TESTS + 1;
            $display("\nTEST %0d: %0s", TESTS, name);
        end
    endtask

    task pass_test;
        begin
            PASSED = PASSED + 1;
            $display("TEST %0d: PASS", TESTS);
        end
    endtask

    // Программная модель терминала принимает физическую линию 8E1.
    // Ни ready, ни результат вычисления из TB в DUT не подставляются.
    always begin
        @(negedge UART_TXD);
        if (SYS_NRST && !DUT.rst_work) begin
            #(BIT_NS/2);
            check(UART_TXD === 0, "UART start bit is missing");
            for (rx_bit = 0; rx_bit < 8; rx_bit = rx_bit + 1) begin
                #BIT_NS;
                observed_byte[rx_bit] = UART_TXD;
            end
            #BIT_NS;
            observed_parity = UART_TXD;
            check(observed_parity === (^observed_byte), "UART parity mismatch");
            #BIT_NS;
            check(UART_TXD === 1, "UART stop bit is missing");
            check(received < 4096, "Terminal buffer overflow");
            terminal[received] = observed_byte;
            received = received + 1;
            $write("%c", observed_byte);
            #(BIT_NS/2);
        end
    end

    always @(posedge DUT.clk_sys) begin
        if (!DUT.rst_work && DUT.cpu_result_valid && DUT.cpu_result_ready) begin
            if ((selftest_results % 2) == 0)
                check(DUT.cpu_result === 128'h7F679D90BEBC24305A468D42B9D4EDCD,
                      "Real accelerator ENC selftest result is wrong");
            else
                check(DUT.cpu_result === 128'h1122334455667700FFEEDDCCBBAA9988,
                      "Real accelerator DEC selftest result is wrong");
            selftest_results = selftest_results + 1;
        end
        // Только наблюдение: TB не пишет память или внутренние регистры CPU.
        if (reload_monitor && DUT.cpu_en && !DUT.rst_work && DUT.PROCESSOR.CORE.pc < 20)
            prefix_seen[DUT.PROCESSOR.CORE.pc] = 1'b1;
    end

    task send_byte;
        input [7:0] value;
        integer bit_index;
        begin
            @(negedge CLK);
            UART_RXD = 0;
            #BIT_NS;
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                UART_RXD = value[bit_index];
                #BIT_NS;
            end
            UART_RXD = ^value;
            #BIT_NS;
            UART_RXD = 1;
            #BIT_NS;
        end
    endtask

    task send_text;
        input [8*96-1:0] text;
        integer length;
        integer position;
        begin
            length = 96;
            while (length > 0 && text[(length-1)*8 +: 8] == 0)
                length = length - 1;
            for (position = length-1; position >= 0; position = position - 1)
                send_byte(text[position*8 +: 8]);
        end
    endtask

    task wait_text;
        input [8*96-1:0] text;
        input integer start;
        output integer after_text;
        integer length;
        integer position;
        integer compare_index;
        integer elapsed;
        reg equal;
        reg found;
        begin
            length = 96;
            while (length > 0 && text[(length-1)*8 +: 8] == 0)
                length = length - 1;
            position = start;
            elapsed = 0;
            found = 0;
            while (!found && elapsed < 100000) begin
                if (position + length <= received) begin
                    equal = 1;
                    for (compare_index = 0; compare_index < length; compare_index = compare_index + 1)
                        if (terminal[position+compare_index] !== text[(length-1-compare_index)*8 +: 8])
                            equal = 0;
                    if (equal)
                        found = 1;
                    else
                        position = position + 1;
                end
                else begin
                    @(posedge CLK);
                    elapsed = elapsed + 1;
                end
            end
            if (!found) $display("\nMissing UART text: %0s", text);
            check(found, "Expected UART text did not arrive");
            after_text = position + length;
        end
    endtask

    task press_button;
        input program_button;
        begin
            @(negedge CLK);
            if (program_button) BTN_PROG = 1;
            else BTN_MODE = 1;
            repeat (40) @(negedge CLK);
            BTN_PROG = 0;
            BTN_MODE = 0;
            repeat (40) @(negedge CLK);
        end
    endtask

    task press_key_button;
        begin
            @(negedge CLK);
            BTN_KEY = 1;
            repeat (40) @(negedge CLK);
            BTN_KEY = 0;
            repeat (40) @(negedge CLK);
        end
    endtask

    task expect_boot;
        input integer start;
        input integer expected_selftests;
        begin
            wait_text({"CPU work",8'h0D,8'h0A}, start, cursor);
            wait_text({"tests passed",8'h0D,8'h0A}, cursor, cursor);
            wait_text({"mode ENC",8'h0D,8'h0A}, cursor, cursor);
            wait_text({"input key",8'h0D,8'h0A}, cursor, cursor);
            check(selftest_results == expected_selftests && DUT.fault === 0 && DUT.mode_dec === 0,
                  "Boot did not complete the two real selftests in ENC mode");
        end
    endtask

    task work_cycle;
        integer transaction_start;
        begin
            transaction_start = cursor;
            send_text({KEY_TEXT,8'h0D,8'h0A});
            wait_text({"key loaded",8'h0D,8'h0A}, transaction_start, cursor);
            wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
            transaction_start = cursor;
            send_text({"qrstuv",8'h0D,8'h0A});
            // Запрос DEC приходит после расчёта ENC, пока хвост ответа ещё идёт по UART.
            // CPU применяет его на границе обмена перед новым приглашением ключа.
            wait_text("1579", transaction_start, scan_end);
            press_button(1'b0);
            wait_text({CIPHER_TEXT,8'h0D,8'h0A}, transaction_start, scan_end);
            wait_text({"mode DEC",8'h0D,8'h0A}, cursor, cursor);
            wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
            check(DUT.mode_dec === 1 && DUT.fault === 0, "DEC request did not reach the accelerator");

            transaction_start = cursor;
            send_text({CIPHER_TEXT,8'h0D,8'h0A});
            wait_text({PLAIN_TEXT,8'h0D,8'h0A}, transaction_start, scan_end);
            wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
            check(DUT.fault === 0, "Working ENC/DEC raised a fault");
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        received = 0;
        cursor = 0;
        selftest_results = 0;
        reload_monitor = 0;
        prefix_seen = 0;
        SYS_NRST = 0;
        UART_RXD = 1;
        BTN_PROG = 0;
        BTN_MODE = 0;
        BTN_KEY = 0;
        $readmemh("prog_reload.mem", reload_words);

        // 1. Предзагрузка, настоящая selftest, рабочие ENC и DEC через последовательные линии.
        begin_test("PRELOADED CPU SELFTEST AND UART ENC DEC");
        repeat (20) @(negedge CLK);
        SYS_NRST = 1;
        expect_boot(0, 2);
        work_cycle;
        pass_test;

        // 2. При пустом ожидании DATA кнопка запрашивает другой ключ, режим DEC сохраняется.
        begin_test("KEY CHANGE BUTTON AND NEW KEY WITHOUT CPU RESET");
        index = cursor;
        press_key_button;
        wait_text({"input key",8'h0D,8'h0A}, index, cursor);
        send_text({"00112233445566778899AABBCCDDEEFF0F1E2D3C4B5A69788796A5B4C3D2E1F0",8'h0D,8'h0A});
        wait_text({"key loaded",8'h0D,8'h0A}, cursor, cursor);
        wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
        check(DUT.mode_dec === 1 && DUT.cpu_key ===
              256'h00112233445566778899AABBCCDDEEFF0F1E2D3C4B5A69788796A5B4C3D2E1F0,
              "Key change lost mode or used the old key");
        index = cursor;
        send_text({"2D27757F0E097DD253766F303ABAFF3A",8'h0D,8'h0A});
        wait_text({"48656C6C6F2C20465047412180000000",8'h0D,8'h0A}, index, cursor);
        wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
        check(selftest_results == 2 && DUT.fault === 0, "Key change restarted CPU or raised a fault");
        pass_test;

        // 3. Смена режима в пустом ожидании DATA не требует отправки сообщения.
        begin_test("IDLE DATA WAIT CHANGES DEC ENC DEC");
        index = cursor;
        press_button(1'b0);
        wait_text({"mode ENC",8'h0D,8'h0A}, index, cursor);
        wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
        check(DUT.mode_dec === 0 && DUT.fault === 0, "Idle DEC to ENC switch failed");
        index = cursor;
        press_button(1'b0);
        wait_text({"mode DEC",8'h0D,8'h0A}, index, cursor);
        wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
        check(DUT.mode_dec === 1 && DUT.fault === 0, "Idle ENC to DEC switch failed");
        pass_test;

        // 4. Повторные нажатия во время ввода ключа не заказывают следующую загрузку.
        begin_test("REPEATED KEY BUTTON DURING KEY INPUT IS COALESCED");
        index = cursor;
        press_key_button;
        wait_text({"input key",8'h0D,8'h0A}, index, cursor);
        press_key_button;
        press_key_button;
        send_text({KEY_TEXT,8'h0D,8'h0A});
        wait_text({"key loaded",8'h0D,8'h0A}, cursor, cursor);
        wait_text({"input data",8'h0D,8'h0A}, cursor, cursor);
        repeat (1000) @(negedge CLK);
        check(DUT.rx_route === 2 && DUT.cpu_key ===
              256'h8899AABBCCDDEEFF0011223344556677FEDCBA98765432100123456789ABCDEF &&
              DUT.mode_dec === 1 && DUT.fault === 0,
              "Repeated key request restarted input or changed the mode");
        pass_test;

        // 5. Новый образ содержит двадцать NOPE и перенесённые абсолютные переходы.
        begin_test("UART REPROGRAMMING WITH TWENTY NOPE AND RESTART");
        index = received;
        press_button(1'b1);
        wait_text({"program start",8'h0D,8'h0A}, index, cursor);
        check(DUT.cpu_en === 0, "CPU is running during programming");
        prefix_seen = 0;
        reload_monitor = 1;
        send_byte((RELOAD_LENGTH >> 8) & 8'hFF);
        send_byte(RELOAD_LENGTH & 8'hFF);
        for (index = 0; index < RELOAD_LENGTH; index = index + 1)
            for (byte_index = 3; byte_index >= 0; byte_index = byte_index - 1)
                send_byte(reload_words[index][byte_index*8 +: 8]);
        wait_text({"program finish",8'h0D,8'h0A}, cursor, cursor);
        expect_boot(cursor, 4);
        for (index = 0; index < 20; index = index + 1)
            check(DUT.PROCESSOR.CORE.PROG.BRAM[index] === 32'd0, "NOPE prefix was not written to PROG");
        check(DUT.PROCESSOR.CORE.PROG.BRAM[20] === 32'h10000000 && (&prefix_seen),
              "Reloaded CPU did not traverse the twenty leading NOPE instructions");
        work_cycle;
        pass_test;

        // 6. Неверный HEX-символ ключа фиксирует протокольную ошибку до reset.
        begin_test("INVALID KEY PRODUCES RESET REQUEST MESSAGE");
        index = received;
        @(negedge CLK);
        SYS_NRST = 0;
        repeat (20) @(negedge CLK);
        SYS_NRST = 1;
        expect_boot(index, 6);
        index = cursor;
        send_text({"G899AABBCCDDEEFF0011223344556677FEDCBA98765432100123456789ABCDEF",8'h0D,8'h0A});
        wait_text({"protocol error; reset device",8'h0D,8'h0A}, index, cursor);
        check(DUT.control === 0 && DUT.rx_route === 0 && DUT.rx_ready === 0,
              "Protocol fault did not close the working input");
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: system_TOP; %0d scenarios; real UART and accelerator", PASSED);
        $finish;
    end

    initial begin
        #20000000;
        $display("\nFAIL: system_TOP timeout");
        $finish;
    end

endmodule
