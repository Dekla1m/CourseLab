`timescale 1ns / 1ps

module tb_router_btw_prog_cpu;

    parameter PROGRAM_PRELOADED = 1'b1;

    reg clk;
    reg rst;
    reg btn_pulse;
    reg finish;
    reg work_enable;
    reg [1:0] rx_route;
    reg fault;
    reg key_done;
    reg data_done;
    reg rx_valid;
    wire rx_ready;
    reg prog_rx_ready;
    reg key_rx_ready;
    reg data_rx_ready;
    wire prog_rx_valid;
    wire key_rx_valid;
    wire data_rx_valid;
    wire prog_en;
    wire key_en;
    wire data_en;
    wire program_loaded;
    wire TX_VALID;
    wire [7:0] TX_DATA;
    reg TX_READY;
    wire mode;
    wire tx_select;

    integer TESTS;
    integer PASSED;

    router_btw_prog_cpu #(
        .PROGRAM_PRELOADED(PROGRAM_PRELOADED)
    ) DUT (
        .clk(clk), .rst(rst), .btn_pulse(btn_pulse), .finish(finish),
        .work_enable(work_enable), .rx_route(rx_route), .fault(fault),
        .key_done(key_done), .data_done(data_done),
        .rx_valid(rx_valid), .rx_ready(rx_ready),
        .prog_rx_ready(prog_rx_ready), .key_rx_ready(key_rx_ready), .data_rx_ready(data_rx_ready),
        .prog_rx_valid(prog_rx_valid), .key_rx_valid(key_rx_valid), .data_rx_valid(data_rx_valid),
        .prog_en(prog_en), .key_en(key_en), .data_en(data_en), .program_loaded(program_loaded),
        .TX_VALID(TX_VALID), .TX_DATA(TX_DATA), .TX_READY(TX_READY), .mode(mode), .tx_select(tx_select)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // В каждый момент допускается только один получатель RX.
    always @(posedge clk)
        if (!rst)
            check(!((prog_en && key_en) || (prog_en && data_en) || (key_en && data_en)),
                  "Two RX receivers enabled together");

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

    task reset_router;
        begin
            @(negedge clk);
            rst = 1;
            btn_pulse = 0;
            finish = 0;
            work_enable = 0;
            rx_route = 0;
            fault = 0;
            key_done = 0;
            data_done = 0;
            rx_valid = 0;
            prog_rx_ready = 1;
            key_rx_ready = 1;
            data_rx_ready = 1;
            TX_READY = 0;
            repeat (3) sample_edge;
            check(TX_VALID === 0 && tx_select === 0 && rx_ready === 0,
                  "Reset left an active transfer");
            check(program_loaded === PROGRAM_PRELOADED, "Preloaded program flag mismatch");
            @(negedge clk);
            rst = 0;
            sample_edge;
        end
    endtask

    task press_button;
        begin
            @(negedge clk);
            btn_pulse = 1;
            sample_edge;
            @(negedge clk);
            btn_pulse = 0;
        end
    endtask

    // Два такта соответствуют IDLE -> RESET_WORK -> COUNT_PROG программатора.
    // Сам CPU_prog здесь не создаётся: TB проверяет только роутер.
    task expect_programmer_reset;
        begin
            check(mode === 1 && program_loaded === 0 && prog_en === 1 &&
                  TX_VALID === 0 && tx_select === 0 && rx_ready === 0 &&
                  prog_rx_valid === 0 && key_en === 0 && data_en === 0,
                  "Forced entry did not start the programmer with closed RX");
            sample_edge;
            check(mode === 1 && prog_en === 1 && program_loaded === 0 &&
                  TX_VALID === 0 && tx_select === 0 && rx_ready === 0 && prog_rx_valid === 0,
                  "Notification or RX opened during the programmer reset");
            sample_edge;
            check(mode === 1 && prog_en === 1 && program_loaded === 0 &&
                  TX_VALID === 0 && tx_select === 1 && rx_ready === 0 && prog_rx_valid === 0,
                  "Start notification was not requested after the reset clock");
        end
    endtask

    task receive_message;
        input [8*40-1:0] expected;
        input integer length;
        integer index;
        integer elapsed;
        reg [7:0] wanted;
        begin
            elapsed = 0;
            while (TX_VALID !== 1'b1 && elapsed < 12) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(TX_VALID === 1 && mode === 1 && tx_select === 1, "Message did not start");
            for (index = 0; index < length; index = index + 1) begin
                wanted = expected[(length-1-index)*8 +: 8];
                @(negedge clk);
                TX_READY = 0;
                #0.1;
                check(TX_VALID === 1 && TX_DATA === wanted, "Message character mismatch");
                check(rx_ready === 0 && prog_rx_valid === 0 &&
                      key_rx_valid === 0 && data_rx_valid === 0, "RX opened during notification");
                if (length == 15)
                    check(prog_en === 1, "Programmer was disabled during start notification");
                if (index == 0 || index == length-1) begin
                    repeat (3) begin
                        sample_edge;
                        check(TX_VALID === 1 && TX_DATA === wanted && mode === 1 && tx_select === 1,
                              "Paused message changed or released CPU early");
                    end
                end
                @(negedge clk);
                TX_READY = 1;
                sample_edge;
            end
            @(negedge clk);
            TX_READY = 0;
            check(TX_VALID === 0 && tx_select === 0, "Last character was repeated");
        end
    endtask

    task complete_loading;
        begin
            @(negedge clk);
            finish = 1;
            sample_edge;
            @(negedge clk);
            finish = 0;
            receive_message({"program finish", 8'h0D, 8'h0A}, 16);
            check(mode === 0 && program_loaded === 1, "CPU was not released after finish");
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        rst = 1;
        btn_pulse = 0;
        finish = 0;
        work_enable = 0;
        rx_route = 0;
        fault = 0;
        key_done = 0;
        data_done = 0;
        rx_valid = 0;
        prog_rx_ready = 1;
        key_rx_ready = 1;
        data_rx_ready = 1;
        TX_READY = 0;

        // 1. Один TB проверяет оба варианта наличия начального образа параметром.
        begin_test("RESET AND PRELOADED PROGRAM POLICY");
        reset_router;
        @(negedge clk);
        work_enable = 1;
        rx_route = 1;
        rx_valid = 1;
        #0.1;
        check(key_en === PROGRAM_PRELOADED && key_rx_valid === PROGRAM_PRELOADED &&
              rx_ready === PROGRAM_PRELOADED, "Unexpected receiver before first programming");
        @(negedge clk);
        rx_valid = 0;
        key_done = 1;
        sample_edge;
        @(negedge clk);
        key_done = 0;
        pass_test;

        // 2. Программатор открывается после стартовой строки, finish - один импульс.
        begin_test("START FINISH MESSAGES AND STALE WORK ENABLE");
        press_button;
        rx_valid = 1;
        finish = 1;
        expect_programmer_reset;
        @(negedge clk);
        finish = 0;
        receive_message({"program start", 8'h0D, 8'h0A}, 15);
        check(mode === 1 && prog_en === 1, "Programmer was not enabled");
        rx_valid = 1;
        #0.1;
        check(prog_rx_valid === 1 && key_rx_valid === 0 && data_rx_valid === 0 && rx_ready === 1,
              "Programmer routing mismatch");
        @(negedge clk);
        prog_rx_ready = 0;
        #0.1;
        check(rx_ready === 0, "Another receiver consumed programmer input");
        rx_valid = 0;
        prog_rx_ready = 1;
        complete_loading;
        check(key_en === 0 && data_en === 0, "Old work enable opened the new session");
        @(negedge clk);
        work_enable = 0;
        sample_edge;
        @(negedge clk);
        work_enable = 1;
        #0.1;
        check(key_en === 1, "New CPU initialization did not arm input");
        pass_test;

        // 3. Рабочий маршрут удерживается, но кнопка принудительно отменяет кадр.
        begin_test("FORCED PROGRAM ENTRY DURING KEY FRAME");
        rx_valid = 1;
        sample_edge;
        @(negedge clk);
        rx_valid = 0;
        rx_route = 2;
        work_enable = 0;
        #0.1;
        check(key_en === 1 && data_en === 0, "Owner changed before the program button");
        rx_valid = 1;
        press_button;
        expect_programmer_reset;
        receive_message({"program start", 8'h0D, 8'h0A}, 15);
        complete_loading;
        pass_test;

        // 4. Сообщение DATA также удерживает маршрут; ошибка закрывает нормальный RX.
        begin_test("DATA OWNER AND FAULT STOP");
        sample_edge;
        @(negedge clk);
        work_enable = 1;
        rx_route = 2;
        rx_valid = 1;
        sample_edge;
        @(negedge clk);
        rx_route = 1;
        rx_valid = 0;
        #0.1;
        check(data_en === 1 && key_en === 0, "Data owner was not retained");
        data_done = 1;
        sample_edge;
        @(negedge clk);
        data_done = 0;
        #0.1;
        // Даже заранее выбранный следующий маршрут ждёт PAUSE после конца кадра.
        rx_valid = 1;
        #0.1;
        repeat (3) begin
            check(key_en === 0 && data_en === 0 && rx_ready === 0 &&
                  key_rx_valid === 0 && data_rx_valid === 0,
                  "Data completion opened the next route before PAUSE");
            sample_edge;
        end
        @(negedge clk);
        rx_route = 0;
        sample_edge;
        @(negedge clk);
        rx_route = 1;
        #0.1;
        check(key_en === 1 && data_en === 0 && rx_ready === 1 && key_rx_valid === 1,
              "PAUSE did not release the next route");
        fault = 1;
        rx_valid = 1;
        #0.1;
        check(rx_ready === 0 && prog_rx_valid === 0 && key_rx_valid === 0 &&
              data_rx_valid === 0 && mode === 0, "Fault did not close RX or stopped CPU");
        pass_test;

        // 5. Reset отменяет сообщение, ожидающее готовности селектора.
        begin_test("RESET CANCELS A PAUSED MESSAGE");
        reset_router;
        press_button;
        expect_programmer_reset;
        sample_edge;
        check(TX_VALID === 1, "No pending message to reset");
        reset_router;
        repeat (3) begin
            sample_edge;
            check(TX_VALID === 0 && tx_select === 0, "Cancelled message reappeared");
        end
        pass_test;

        // 6. Завершение ключа закрывает старый маршрут до нового PAUSE.
        begin_test("KEY COMPLETION WAITS FOR CPU PAUSE");
        reset_router;
        if (!PROGRAM_PRELOADED) begin
            press_button;
            expect_programmer_reset;
            receive_message({"program start", 8'h0D, 8'h0A}, 15);
            complete_loading;
            sample_edge;
        end
        @(negedge clk);
        work_enable = 1;
        rx_route = 1;
        rx_valid = 1;
        sample_edge;
        @(negedge clk);
        rx_route = 0;
        sample_edge;
        check(key_en === 1 && key_rx_valid === 1,
              "PAUSE interrupted an already started key frame");
        @(negedge clk);
        rx_route = 1;
        key_done = 1;
        sample_edge;
        @(negedge clk);
        key_done = 0;
        #0.1;
        repeat (3) begin
            check(key_en === 0 && data_en === 0 && rx_ready === 0 &&
                  key_rx_valid === 0 && data_rx_valid === 0,
                  "Old key route reopened after completion");
            sample_edge;
        end
        @(negedge clk);
        rx_route = 2;
        sample_edge;
        check(rx_ready === 0 && data_en === 0,
              "Direct KEY to DATA change bypassed PAUSE");
        @(negedge clk);
        work_enable = 0;
        sample_edge;
        @(negedge clk);
        work_enable = 1;
        sample_edge;
        check(rx_ready === 0, "Work enable bypassed PAUSE");
        @(negedge clk);
        rx_route = 0;
        sample_edge;
        @(negedge clk);
        rx_route = 2;
        #0.1;
        check(data_en === 1 && data_rx_valid === 1 && rx_ready === 1,
              "New DATA route was not enabled after PAUSE");
        pass_test;

        // 7. Незаконченные данные также не задерживают вход в программатор.
        begin_test("FORCED PROGRAM ENTRY DURING DATA FRAME");
        sample_edge;
        check(data_en === 1 && data_done === 0, "Data frame did not start");
        press_button;
        expect_programmer_reset;
        receive_message({"program start", 8'h0D, 8'h0A}, 15);
        complete_loading;
        pass_test;

        // 8. Старая ошибка не запрещает запуск сброса рабочей части.
        begin_test("FORCED PROGRAM ENTRY WITH OLD FAULT");
        @(negedge clk);
        fault = 1;
        rx_valid = 1;
        press_button;
        expect_programmer_reset;
        @(negedge clk);
        // В системе старый fault очистится сбросом MMIO; здесь это сигнал TB.
        fault = 0;
        receive_message({"program start", 8'h0D, 8'h0A}, 15);
        complete_loading;
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("ALL PASS: router_btw_prog_cpu; %0d scenarios; preloaded=%0d", PASSED, PROGRAM_PRELOADED);
        $finish;
    end

    initial begin
        #15000;
        $display("FAIL: router_btw_prog_cpu timeout");
        $finish;
    end

endmodule
