`timescale 1ns / 1ps

// Один DUT. Проверяем синхронное чтение и восемь независимых слов результата.
module tb_mmio_regs;

    reg clk;
    reg rst;
    reg [15:0] mmio_addr_r;
    reg [15:0] mmio_addr_w;
    reg [15:0] mmio_data_w;
    reg mmio_re;
    reg mmio_we;
    wire [15:0] mmio_data_r;
    reg [8:0] status_in;
    reg [8:0] errors_in;
    reg [2:0] events_in;
    wire fault;
    reg button_mode;
    reg button_key;
    reg cpu_tx_full;
    wire [7:0] cpu_tx_data;
    wire cpu_tx_we;
    reg [9:0] cpu_rx_data;
    reg cpu_rx_valid;
    wire cpu_rx_ready;
    reg key_ready;
    wire [255:0] key_data;
    wire key_valid;
    reg block_ready;
    wire [127:0] block_data;
    wire block_valid;
    reg [127:0] result_data;
    reg result_valid;
    wire result_ready;
    wire [2:0] control;
    wire [1:0] rx_route;
    wire tx_owner;

    localparam [127:0] RESULT = 128'hfedcba98765432100123456789abcdef;

    integer TESTS;
    integer PASSED;
    integer word_index;
    integer rx_taken;

    mmio_regs dut (
        .clk(clk), .rst(rst),
        .mmio_addr_r(mmio_addr_r), .mmio_addr_w(mmio_addr_w),
        .mmio_data_w(mmio_data_w), .mmio_re(mmio_re), .mmio_we(mmio_we),
        .mmio_data_r(mmio_data_r), .status_in(status_in), .errors_in(errors_in),
        .events_in(events_in), .fault(fault), .button_mode(button_mode), .button_key(button_key),
        .cpu_tx_full(cpu_tx_full), .cpu_tx_data(cpu_tx_data), .cpu_tx_we(cpu_tx_we),
        .cpu_rx_data(cpu_rx_data), .cpu_rx_valid(cpu_rx_valid), .cpu_rx_ready(cpu_rx_ready),
        .key_ready(key_ready), .key_data(key_data), .key_valid(key_valid),
        .block_ready(block_ready), .block_data(block_data), .block_valid(block_valid),
        .result_data(result_data), .result_valid(result_valid), .result_ready(result_ready),
        .control(control), .rx_route(rx_route), .tx_owner(tx_owner)
    );

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // Считаем только фактически подтверждённые байты, включая соседние такты.
    always @(posedge clk)
        if (cpu_rx_valid && cpu_rx_ready)
            rx_taken = rx_taken + 1;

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

    task write_word;
        input [15:0] address;
        input [15:0] value;
        begin
            @(negedge clk);
            mmio_addr_w = address;
            mmio_data_w = value;
            mmio_we = 1'b1;
            sample_edge;
            @(negedge clk);
            mmio_we = 1'b0;
        end
    endtask

    task read_word;
        input [15:0] address;
        input [15:0] expected;
        reg [15:0] previous_value;
        begin
            @(negedge clk);
            previous_value = mmio_data_r;
            mmio_addr_r = address;
            mmio_re = 1'b1;
            #0.2;
            check(mmio_data_r === previous_value, "Read changed before the clock edge");
            sample_edge;
            if (mmio_data_r !== expected) begin
                $display("address=%h expected=%h actual=%h", address, expected, mmio_data_r);
                check(1'b0, "Wrong synchronous read value");
            end
            @(negedge clk);
            mmio_re = 1'b0;
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        rx_taken = 0;
        rst = 1'b1;
        mmio_addr_r = 16'd0;
        mmio_addr_w = 16'd0;
        mmio_data_w = 16'd0;
        mmio_re = 1'b0;
        mmio_we = 1'b0;
        status_in = 9'h141;
        errors_in = 9'd0;
        events_in = 3'd0;
        button_mode = 1'b1;
        button_key = 1'b0;
        cpu_tx_full = 1'b0;
        cpu_rx_data = 10'd0;
        cpu_rx_valid = 1'b0;
        key_ready = 1'b1;
        block_ready = 1'b1;
        result_data = 128'd0;
        result_valid = 1'b0;
        repeat (3) sample_edge;
        @(negedge clk);
        rst = 1'b0;

        // 1. Обычные регистры остались в том же однотактном интерфейсе чтения.
        begin_test("FIXED REGISTERS AND EMPTY RESULT");
        write_word(16'h8000, 16'd5);
        write_word(16'h8010, 16'd2);
        write_word(16'h8011, 16'd1);
        read_word(16'h8000, 16'd5);
        read_word(16'h8001, {7'd0, status_in[8:6], 1'b1, 1'b0, 1'b1, 1'b1, status_in[1:0]});
        read_word(16'h8002, 16'd0);
        read_word(16'h8003, 16'd1);
        read_word(16'h8010, 16'd2);
        read_word(16'h8011, 16'd1);
        read_word(16'h8120, 16'd0);
        @(negedge clk);
        events_in = 3'b101;
        sample_edge;
        @(negedge clk);
        events_in = 3'd0;
        read_word(16'h8004, 16'd5);
        check(fault === 0, "Valid reads raised an access fault");
        pass_test;

        // 2. Снимок удерживается до ACK; первое и последнее слова не переставлены.
        begin_test("ALL EIGHT RESULT WORDS AND SNAPSHOT UNTIL ACK");
        @(negedge clk);
        result_data = RESULT;
        result_valid = 1'b1;
        sample_edge;
        check(result_ready === 0, "Result snapshot was not captured");
        @(negedge clk);
        result_data = ~RESULT;
        sample_edge;
        @(negedge clk);
        result_valid = 1'b0;
        for (word_index = 0; word_index < 8; word_index = word_index + 1)
            read_word(16'h8120 + word_index, RESULT[word_index * 16 +: 16]);
        write_word(16'h8040, 16'd4);
        check(result_ready === 1, "ACK did not release the snapshot");
        read_word(16'h8120, 16'd0);
        read_word(16'h8127, 16'd0);
        pass_test;

        // 3. Одновременное чтение видит прежнее состояние, как и до оптимизации.
        begin_test("READ ON CAPTURE EDGE AND HOLD WITHOUT READ ENABLE");
        @(negedge clk);
        mmio_addr_r = 16'h8127;
        mmio_re = 1'b1;
        result_data = RESULT;
        result_valid = 1'b1;
        sample_edge;
        check(mmio_data_r === 0, "Read exposed a result before its capture edge");
        @(negedge clk);
        result_valid = 1'b0;
        sample_edge;
        check(mmio_data_r === RESULT[127:112], "Captured result was not readable next cycle");
        @(negedge clk);
        mmio_re = 1'b0;
        mmio_addr_r = 16'h8000;
        repeat (2) sample_edge;
        check(mmio_data_r === RESULT[127:112], "Read output changed without enable");
        pass_test;

        // 4. Пустое чтение безопасно; другой адрес не забирает ожидающий байт.
        begin_test("CPU RX EMPTY AND UNRELATED ACCESS");
        cpu_rx_data = 10'h3A5;
        read_word(16'h8030, 16'd0);
        check(rx_taken == 0 && cpu_rx_ready === 0 && fault === 0,
              "Empty RX read consumed a byte or raised a fault");
        @(negedge clk);
        cpu_rx_valid = 1'b1;
        read_word(16'h8000, 16'd5);
        write_word(16'h8011, 16'd0);
        check(rx_taken == 0 && cpu_rx_ready === 0,
              "Unrelated access consumed the RX byte");
        pass_test;

        // 5. Байты и ошибки передаются целиком; каждый фронт чтения забирает один байт.
        begin_test("CPU RX FLAGS AND BACK TO BACK READS");
        @(negedge clk);
        mmio_addr_r = 16'h8030;
        mmio_re = 1'b1;
        #0.2;
        check(cpu_rx_ready === 1 && rx_taken == 0,
              "RX read acknowledgement is missing or premature");
        sample_edge;
        check(mmio_data_r === 16'h83A5 && rx_taken == 1,
              "RX byte, flags or first read count mismatch");
        @(negedge clk);
        cpu_rx_data = 10'd0;
        sample_edge;
        check(mmio_data_r === 16'h8000 && rx_taken == 2,
              "Second RX byte or zero-byte validity was lost");
        @(negedge clk);
        mmio_re = 1'b0;
        cpu_rx_data = 10'h055;
        repeat (2) sample_edge;
        check(cpu_rx_ready === 0 && rx_taken == 2 && mmio_data_r === 16'h8000,
              "RX byte consumed or read output changed without enable");
        @(negedge clk);
        cpu_rx_valid = 1'b0;
        read_word(16'h8030, 16'd0);
        check(rx_taken == 2 && fault === 0, "Empty RX after valid bytes failed");
        pass_test;

        // 6. Сброс блокирует забор; запись в регистр только для чтения даёт ошибку доступа.
        begin_test("CPU RX RESET AND READ ONLY ACCESS");
        @(negedge clk);
        rst = 1'b1;
        cpu_rx_valid = 1'b1;
        mmio_addr_r = 16'h8030;
        mmio_re = 1'b1;
        #0.2;
        check(cpu_rx_ready === 0, "Reset did not block RX acknowledgement");
        sample_edge;
        check(mmio_data_r === 0 && rx_taken == 2,
              "RX read was accepted during reset");
        @(negedge clk);
        rst = 1'b0;
        mmio_re = 1'b0;
        write_word(16'h8030, 16'hFFFF);
        check(cpu_rx_ready === 0 && rx_taken == 2,
              "Write to RX consumed the pending byte");
        read_word(16'h8002, 16'h0080);
        check(fault === 1, "Write to read-only RX did not raise an access fault");
        @(negedge clk);
        rst = 1'b1;
        cpu_rx_valid = 1'b0;
        sample_edge;
        @(negedge clk);
        rst = 1'b0;
        check(fault === 0, "Reset did not clear the access fault");
        pass_test;

        // 7. Кнопка даёт сохраняемый запрос; чтение не сбрасывает, новое нажатие сильнее W1C.
        begin_test("KEY REQUEST STICKY W1C AND SET PRIORITY");
        read_word(16'h8005, 16'd0);
        @(negedge clk);
        button_key = 1'b1;
        sample_edge;
        @(negedge clk);
        button_key = 1'b0;
        repeat (3) sample_edge;
        read_word(16'h8005, 16'd1);
        read_word(16'h8005, 16'd1);
        write_word(16'h8005, 16'd0);
        read_word(16'h8005, 16'd1);
        write_word(16'h8005, 16'd1);
        read_word(16'h8005, 16'd0);
        @(negedge clk);
        mmio_addr_w = 16'h8005;
        mmio_data_w = 16'd1;
        mmio_we = 1'b1;
        button_key = 1'b1;
        sample_edge;
        @(negedge clk);
        mmio_we = 1'b0;
        button_key = 1'b0;
        read_word(16'h8005, 16'd1);
        check(fault === 0, "Valid key-request access raised a fault");
        @(negedge clk);
        rst = 1'b1;
        sample_edge;
        @(negedge clk);
        rst = 1'b0;
        read_word(16'h8005, 16'd0);
        pass_test;

        // 8. Соседний адрес не становится псевдонимом окна результатов.
        begin_test("RESULT WINDOW BOUNDARY AND STICKY ACCESS ERROR");
        read_word(16'h8128, 16'd0);
        read_word(16'h8002, 16'h0080);
        check(fault === 1, "Invalid result address did not raise a sticky fault");
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: mmio_regs; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #20000;
        $display("FAIL: mmio_regs timeout");
        $finish;
    end

endmodule
