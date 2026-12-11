`timescale 1ns / 1ps

module tb_create_output_order;

    reg clk;
    reg rst;
    reg [127:0] packet;
    reg packet_valid;
    reg packet_last;
    wire packet_ready;
    wire [7:0] out_data;
    wire out_valid;
    wire out_last;
    reg out_ready;

    integer TESTS;
    integer PASSED;

    Create_output_order DUT (
        .clk(clk), .rst(rst), .packet(packet), .packet_valid(packet_valid),
        .packet_last(packet_last), .packet_ready(packet_ready),
        .out_data(out_data), .out_valid(out_valid), .out_last(out_last), .out_ready(out_ready)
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

    task reset_formatter;
        begin
            @(negedge clk);
            rst = 1;
            packet_valid = 0;
            out_ready = 0;
            repeat (2) sample_edge;
            check(out_valid === 0 && out_last === 0 && packet_ready === 0, "Reset outputs mismatch");
            @(negedge clk);
            rst = 0;
            sample_edge;
            check(packet_ready === 1, "Formatter did not return to idle");
        end
    endtask

    task send_packet;
        input [127:0] value;
        input last;
        begin
            @(negedge clk);
            check(packet_ready === 1, "Packet receiver is not ready");
            packet = value;
            packet_last = last;
            packet_valid = 1;
            sample_edge;
            check(packet_ready === 0 && out_valid === 1, "Packet was not captured");
            @(negedge clk);
            packet_valid = 0;
            packet = ~value;
            packet_last = !last;
        end
    endtask

    task expect_chars;
        input [8*40-1:0] expected;
        input integer length;
        input final_message;
        integer index;
        reg [7:0] wanted;
        reg last;
        begin
            for (index = 0; index < length; index = index + 1) begin
                wanted = expected[(length-1-index)*8 +: 8];
                last = final_message && (index == length-1);
                @(negedge clk);
                out_ready = 0;
                #0.1;
                check(out_valid === 1 && out_data === wanted && out_last === last,
                      "ASCII byte, order or last mismatch");
                if (index == 0 || index == 15 || index >= 31) begin
                    repeat (2) begin
                        sample_edge;
                        check(out_valid === 1 && out_data === wanted && out_last === last,
                              "Output changed under backpressure");
                        check(packet_ready === 0, "Busy formatter accepted another packet");
                    end
                end
                @(negedge clk);
                out_ready = 1;
                sample_edge;
            end
            @(negedge clk);
            out_ready = 0;
            check(packet_ready === 1 && out_valid === 0 && out_last === 0,
                  "Formatter emitted an extra character");
        end
    endtask

    initial begin
        TESTS = 0;
        PASSED = 0;
        rst = 1;
        packet = 0;
        packet_valid = 0;
        packet_last = 0;
        out_ready = 0;

        // 1. Все шестнадцатеричные символы, старшие байты первыми, CRLF и паузы.
        begin_test("ASCII ORDER AND BACKPRESSURE INCLUDING CR LF");
        reset_formatter;
        send_packet(128'h0123456789ABCDEFFEDCBA9876543210, 1'b1);
        expect_chars({"0123456789ABCDEFFEDCBA9876543210", 8'h0D, 8'h0A}, 34, 1'b1);
        pass_test;

        // 2. CRLF появляется только после последнего блока сообщения.
        begin_test("TWO BLOCKS AND A GAP INSIDE ONE MESSAGE");
        send_packet(128'd0, 1'b0);
        expect_chars("00000000000000000000000000000000", 32, 1'b0);
        repeat (3) begin
            sample_edge;
            check(out_valid === 0, "Gap emitted a byte");
        end
        send_packet({128{1'b1}}, 1'b1);
        expect_chars({"FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF", 8'h0D, 8'h0A}, 34, 1'b1);
        pass_test;

        // 3. Сброс отменяет частично выданный блок и его метку last.
        begin_test("RESET CANCELS PARTIAL OUTPUT AND ALLOWS RESTART");
        send_packet(128'd0, 1'b1);
        @(negedge clk);
        out_ready = 1;
        repeat (5) sample_edge;
        reset_formatter;
        repeat (3) begin
            sample_edge;
            check(out_valid === 0, "Cancelled output reappeared");
        end
        send_packet({128{1'b1}}, 1'b1);
        expect_chars({"FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF", 8'h0D, 8'h0A}, 34, 1'b1);
        pass_test;

        $display("\nTESTS PASSED: %0d / %0d", PASSED, TESTS);
        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $display("ALL PASS: Create_output_order; %0d scenarios", PASSED);
        $finish;
    end

    initial begin
        #20000;
        $display("FAIL: Create_output_order timeout");
        $finish;
    end

endmodule
