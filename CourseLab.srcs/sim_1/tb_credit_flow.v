`timescale 1ns / 1ps

module tb_credit_flow;
    parameter RESULT_DEPTH = 64;
    localparam CAPACITY = (RESULT_DEPTH < 64) ? 64 : RESULT_DEPTH;
    localparam BLOCKS = CAPACITY + 32;
    localparam [255:0] KEY = 256'h8899aabbccddeeff0011223344556677fedcba98765432100123456789abcdef;
    `include "kuz_reference.vh"

    reg clk_sys;
    reg clk_core;
    reg rst_sys;
    reg rst_core;
    reg [2:0] control;
    reg uart_done;
    reg [255:0] cpu_key;
    reg cpu_key_valid;
    wire cpu_key_ready;
    reg [127:0] work_block;
    reg work_valid;
    reg work_last;
    wire work_ready;
    wire [127:0] result;
    wire result_valid;
    wire result_last;
    reg result_ready;
    wire key_applied;
    wire overflow;
    wire busy;
    integer TESTS;
    integer PASSED;
    integer sent;
    integer received;
    integer issued_blocks;
    integer written_blocks;
    integer reservations;
    integer returns;
    integer applied;
    integer elapsed;
    integer i;
    integer j;
    reg expected_last [0:511];
    reg blocked;
    reg [127:0] held;
    reg held_last;

    accelerator_adapter #(.RESULT_DEPTH(RESULT_DEPTH)) DUT (
        .clk_sys(clk_sys), .clk_core(clk_core), .rst_sys(rst_sys), .rst_core(rst_core),
        .fault(1'b0), .control(control), .uart_done(uart_done),
        .cpu_key(cpu_key), .cpu_key_valid(cpu_key_valid), .cpu_key_ready(cpu_key_ready),
        .cpu_block(128'd0), .cpu_block_valid(1'b0), .cpu_block_ready(),
        .cpu_result(), .cpu_result_valid(), .cpu_result_ready(1'b1),
        .work_key(256'd0), .work_key_valid(1'b0), .work_key_ready(),
        .work_block(work_block), .work_block_valid(work_valid), .work_block_last(work_last),
        .work_block_ready(work_ready), .work_result(result), .work_result_valid(result_valid),
        .work_result_last(result_last), .work_result_ready(result_ready),
        .key_applied(key_applied), .data_accepted(), .busy(busy), .keys_ready(),
        .mode_dec(), .work_pending(), .overflow(overflow)
    );

    initial clk_sys = 0;
    initial clk_core = 0;
    always #5 clk_sys = !clk_sys;
    always #2.5 clk_core = !clk_core;

    task check;
        input condition;
        input [8*110-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL: test %0d: %0s", TESTS, message);
                $finish;
            end
        end
    endtask

    task begin_test;
        input [8*110-1:0] message;
        begin
            TESTS = TESTS + 1;
            $display("TEST %0d: %0s", TESTS, message);
        end
    endtask

    task pass_test;
        begin
            PASSED = PASSED + 1;
            $display("PASS %0d", TESTS);
        end
    endtask

    task sys_edge;
        begin @(posedge clk_sys); #0.3; end
    endtask

    task reset_dut;
        begin
            @(negedge clk_sys);
            rst_sys = 1;
            rst_core = 1;
            control = 4;
            cpu_key_valid = 0;
            work_valid = 0;
            result_ready = 0;
            uart_done = 0;
            repeat (8) sys_edge;
            @(negedge clk_sys);
            rst_sys = 0;
            rst_core = 0;
            repeat (12) sys_edge;
        end
    endtask

    task load_key;
        begin
            elapsed = 0;
            while (!cpu_key_ready && elapsed < 200) begin sys_edge; elapsed = elapsed + 1; end
            check(cpu_key_ready, "CPU key input timeout");
            @(negedge clk_sys);
            cpu_key = KEY;
            cpu_key_valid = 1;
            @(posedge clk_sys);
            while (!cpu_key_ready) @(posedge clk_sys);
            @(negedge clk_sys);
            cpu_key_valid = 0;
            elapsed = 0;
            while (applied == 0 && elapsed < 1000) begin sys_edge; elapsed = elapsed + 1; end
            check(applied == 1, "Key commit timeout or duplicate notification");
            repeat (16) sys_edge;
            check(DUT.credits == CAPACITY, "Key acknowledgement did not return its credit");
            @(negedge clk_sys);
            control = 1;
            repeat (16) sys_edge;
        end
    endtask

    task send_block;
        input integer number;
        input last;
        begin
            @(negedge clk_sys);
            work_block = plain_block(number);
            work_last = last;
            work_valid = 1;
            @(posedge clk_sys);
            while (!work_ready) @(posedge clk_sys);
            @(negedge clk_sys);
            work_valid = 0;
        end
    endtask

    // Учитываем только реальные передачи. FIFO кредитов читается в домене core.
    always @(posedge clk_core)
        if (rst_core) begin
            reservations = 0;
            returns = 0;
            issued_blocks = 0;
            written_blocks = 0;
        end
        else begin
            if (DUT.issue) reservations = reservations + 1;
            if (DUT.credit_valid) returns = returns + 1;
            if (DUT.block_issue) issued_blocks = issued_blocks + 1;
            if (DUT.return_write && !DUT.key_commit) written_blocks = written_blocks + 1;
            #0.2;
            check(DUT.credits == CAPACITY - reservations + returns, "Credit conservation violated");
            check(DUT.credits <= CAPACITY && !overflow, "Credit range or FIFO overflow");
        end

    always @(posedge clk_sys)
        if (rst_sys) begin
            sent = 0;
            received = 0;
            applied = 0;
            blocked = 0;
        end
        else begin
            if (key_applied) applied = applied + 1;
            if (blocked)
                check(result_valid && result === held && result_last === held_last, "Blocked result changed");
            if (work_valid && work_ready) begin
                expected_last[sent] = work_last;
                sent = sent + 1;
            end
            if (result_valid && result_ready) begin
                check(received < sent, "Duplicate or unexpected result");
                check(result === reference_block(plain_block(received)), "Ciphertext/order mismatch");
                check(result_last === expected_last[received], "Wrong last marker");
                received = received + 1;
            end
            blocked = result_valid && !result_ready;
            held = result;
            held_last = result_last;
        end

    initial begin
        TESTS = 0;
        PASSED = 0;
        rst_sys = 1;
        rst_core = 1;
        control = 4;
        uart_done = 0;
        cpu_key = 0;
        cpu_key_valid = 0;
        work_block = 0;
        work_valid = 0;
        work_last = 0;
        result_ready = 0;

        begin_test("CPU KEY AND MINIMUM 64-WORD RESULT CAPACITY");
        reset_dut;
        check(DUT.RESULTS.FIFO_DEPTH == CAPACITY && CAPACITY >= 64, "Wrong physical result FIFO depth");
        load_key;
        pass_test;

        begin_test("CREDIT EXHAUSTION, OUTPUT STALLS, NO LOSS OR DUPLICATES");
        fork
            begin
                for (i = 0; i < BLOCKS; i = i + 1)
                    send_block(i, i == BLOCKS-1);
            end
            begin
                elapsed = 0;
                while ((DUT.credits != 0 || written_blocks != CAPACITY || !DUT.command_full) && elapsed < 3000) begin
                    sys_edge;
                    elapsed = elapsed + 1;
                end
                check(DUT.credits == 0 && written_blocks == CAPACITY && DUT.command_full,
                      "Credit budget did not stop input before overflowing RESULTS");
                repeat (60) sys_edge;
                check(issued_blocks == CAPACITY && written_blocks == CAPACITY && received == 0,
                      "New block issued without a reserved result slot");
                repeat (12) begin
                    @(negedge clk_sys); result_ready = 1;
                    repeat (2) sys_edge;
                    @(negedge clk_sys); result_ready = 0;
                    repeat (3) sys_edge;
                end
                @(negedge clk_sys); result_ready = 1;
                elapsed = 0;
                while (received < BLOCKS && elapsed < 3000) begin sys_edge; elapsed = elapsed + 1; end
                check(received == BLOCKS, "Output drain timeout");
            end
        join
        repeat (20) sys_edge;
        check(sent == BLOCKS && received == BLOCKS && DUT.credits == CAPACITY && !overflow,
              "Final counts or returned credit count mismatch");
        pass_test;

        begin_test("NEXT MESSAGE REUSES CPU KEY WITHOUT RELOADING");
        @(negedge clk_sys); uart_done = 1;
        sys_edge;
        @(negedge clk_sys); uart_done = 0;
        send_block(BLOCKS, 0);
        send_block(BLOCKS+1, 1);
        elapsed = 0;
        while (received < BLOCKS+2 && elapsed < 1000) begin sys_edge; elapsed = elapsed + 1; end
        repeat (20) sys_edge;
        check(received == BLOCKS+2 && applied == 1 && DUT.credits == CAPACITY && !busy && !overflow,
              "Repeated message did not reuse the loaded key correctly");
        pass_test;

        begin_test("RESET WITH RESERVED RESULTS STILL IN FLIGHT");
        @(negedge clk_sys); result_ready = 0;
        for (j = 0; j < CAPACITY; j = j + 1)
            send_block(BLOCKS+2+j, j == CAPACITY-1);
        elapsed = 0;
        while (DUT.credits != 0 && elapsed < 1000) begin sys_edge; elapsed = elapsed + 1; end
        check(DUT.credits == 0 && written_blocks < BLOCKS+2+CAPACITY,
              "No outstanding calculations before reset");
        reset_dut;
        load_key;
        check(received == 0, "Pre-reset result leaked into the new session");
        @(negedge clk_sys); result_ready = 1;
        send_block(0, 1);
        elapsed = 0;
        while (received < 1 && elapsed < 1000) begin sys_edge; elapsed = elapsed + 1; end
        repeat (20) sys_edge;
        check(received == 1 && DUT.credits == CAPACITY && !overflow,
              "Reset left stale results or incorrect credits");
        pass_test;

        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: credit_flow; %0d scenarios; depth=%0d; blocks=%0d", PASSED, CAPACITY, received);
        $finish;
    end

    initial begin
        #200000;
        $display("FAIL: credit_flow timeout");
        $finish;
    end
endmodule
