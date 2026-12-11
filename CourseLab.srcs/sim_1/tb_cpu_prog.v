`timescale 1ns / 1ps

module tb_cpu_prog;

    reg clk;
    reg rst;
    reg [9:0] TX_DATA;
    reg TX_VALID;
    reg prog_en;

    wire [9:0] prog_pc;
    wire [31:0] prog_data;
    wire prog_cmd_ready;
    wire finish;
    wire work_rst_req;
    wire TX_READY;

    integer TESTS;
    integer PASSED;
    integer reset_count;
    integer write_count;
    integer finish_count;
    reg previous_reset;

    reg [9:0] expected_pc [0:2];
    reg [31:0] expected_data [0:2];

    CPU_prog DUT (
        .clk(clk),
        .rst(rst),
        .TX_DATA(TX_DATA),
        .TX_VALID(TX_VALID),
        .prog_en(prog_en),
        .prog_pc(prog_pc),
        .prog_data(prog_data),
        .prog_cmd_ready(prog_cmd_ready),
        .finish(finish),
        .work_rst_req(work_rst_req),
        .TX_READY(TX_READY)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // Наблюдаются выходы до фронта, на котором память приняла бы запись.
    always @(posedge clk)
        if (rst)
            previous_reset = 0;
        else begin
            if (work_rst_req) begin
                check(!previous_reset, "Reset request lasted longer than one clock");
                check(!TX_READY && !prog_cmd_ready && !finish,
                      "Transfer was enabled during the reset pulse");
                reset_count = reset_count + 1;
            end
            previous_reset = work_rst_req;

            if (prog_cmd_ready) begin
                check(write_count < 3, "Unexpected program write");
                check(prog_pc === expected_pc[write_count] &&
                      prog_data === expected_data[write_count], "Program word or address mismatch");
                write_count = write_count + 1;
            end
            if (finish)
                finish_count = finish_count + 1;
        end

    task check;
        input condition;
        input [8*100-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL: TEST %0d: %0s", TESTS, message);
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

    task sample_edge;
        begin
            @(posedge clk);
            #0.2;
        end
    endtask

    task start_programming;
        begin
            @(negedge clk);
            prog_en = 1;
            // Ранний valid не должен стать первым байтом заголовка во время сброса.
            TX_DATA = 10'h0AA;
            TX_VALID = 1;
            sample_edge;
            check(work_rst_req === 1 && TX_READY === 0, "No reset pulse before programming");
            sample_edge;
            check(work_rst_req === 0 && TX_READY === 1, "Header input did not open after reset");
            @(negedge clk);
            TX_VALID = 0;
        end
    endtask

    task send_byte;
        input [7:0] value;
        integer elapsed;
        begin
            @(negedge clk);
            elapsed = 0;
            while (TX_READY !== 1'b1 && elapsed < 12) begin
                @(negedge clk);
                elapsed = elapsed + 1;
            end
            check(TX_READY === 1, "Input did not become ready");
            TX_DATA = {2'd0, value};
            TX_VALID = 1;
            sample_edge;
            @(negedge clk);
            TX_VALID = 0;
        end
    endtask

    task wait_finish;
        input integer expected_writes;
        input integer expected_finishes;
        integer elapsed;
        begin
            elapsed = 0;
            while (finish !== 1'b1 && elapsed < 12) begin
                sample_edge;
                elapsed = elapsed + 1;
            end
            check(finish === 1 && write_count == expected_writes,
                  "Finish is missing or precedes the final write");
            sample_edge;
            check(finish === 0 && finish_count == expected_finishes, "Finish is not a single pulse");
            repeat (3) sample_edge;
            check(work_rst_req === 0 && TX_READY === 0, "Held prog_en restarted programming");
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        reset_count = 0;
        write_count = 0;
        finish_count = 0;
        previous_reset = 0;
        clk = 0;
        rst = 1;
        TX_DATA = 0;
        TX_VALID = 0;
        prog_en = 0;
        expected_pc[0] = 0;
        expected_pc[1] = 1;
        expected_pc[2] = 0;
        expected_data[0] = 32'h1234ABCD;
        expected_data[1] = 32'h76543210;
        expected_data[2] = 32'hDEADBEEF;

        // 1. Сброс предшествует заголовку; порядок байтов и последняя запись сохраняются.
        begin_test("SINGLE RESET PULSE BEFORE TWO WORD PROGRAM");
        repeat (2) sample_edge;
        check(work_rst_req === 0 && TX_READY === 0, "Hardware reset left active outputs");
        @(negedge clk);
        rst = 0;
        start_programming;
        check(reset_count == 1, "Wrong number of reset pulses");
        send_byte(8'h00);
        send_byte(8'h02);
        send_byte(8'h12);
        send_byte(8'h34);
        send_byte(8'hAB);
        send_byte(8'hCD);
        send_byte(8'h76);
        send_byte(8'h54);
        send_byte(8'h32);
        send_byte(8'h10);
        wait_finish(2, 1);
        check(reset_count == 1, "Programming produced an extra reset");
        pass_test;

        // 2. Новый сеанс после снятия prog_en снова выдаёт ровно один импульс.
        begin_test("REPROGRAMMING PRODUCES A NEW RESET PULSE");
        @(negedge clk);
        prog_en = 0;
        sample_edge;
        start_programming;
        check(reset_count == 2, "Second programming session has no reset pulse");
        send_byte(8'h00);
        send_byte(8'h01);
        send_byte(8'hDE);
        send_byte(8'hAD);
        send_byte(8'hBE);
        send_byte(8'hEF);
        wait_finish(3, 2);
        check(reset_count == 2, "Second session produced an extra reset");
        pass_test;

        // 3. Аппаратный reset отменяет вход в сеанс и снимает запрос рабочего сброса.
        begin_test("HARDWARE RESET CANCELS A PENDING START");
        @(negedge clk);
        prog_en = 0;
        sample_edge;
        @(negedge clk);
        prog_en = 1;
        sample_edge;
        check(work_rst_req === 1, "No pending reset request to cancel");
        @(negedge clk);
        rst = 1;
        prog_en = 0;
        sample_edge;
        check(work_rst_req === 0 && TX_READY === 0 && prog_cmd_ready === 0 && finish === 0,
              "Hardware reset did not cancel programming");
        @(negedge clk);
        rst = 0;
        repeat (3) sample_edge;
        check(work_rst_req === 0 && TX_READY === 0 && write_count == 3 && finish_count == 2,
              "Cancelled programming resumed by itself");
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: CPU_prog; %0d scenarios; reset pulse=1 clock", PASSED);
        $finish;
    end

    initial begin
        #5000;
        $display("FAIL: CPU_prog timeout");
        $finish;
    end

endmodule
