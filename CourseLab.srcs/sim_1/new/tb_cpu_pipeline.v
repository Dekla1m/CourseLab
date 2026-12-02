`timescale 1ns / 1ps

module tb_cpu_pipeline;

    localparam [4:0] NOPE = 5'd0;
    localparam [4:0] LTM  = 5'd2;
    localparam [4:0] MTR  = 5'd3;
    localparam [4:0] RTM  = 5'd5;
    localparam [4:0] ADD  = 5'd7;
    localparam [4:0] SUB  = 5'd8;
    localparam [4:0] JMP  = 5'd14;
    localparam [4:0] JMPC = 5'd15;
    localparam [4:0] JMPL = 5'd16;

    localparam PROGRAM_LENGTH = 32;

    localparam [15:0] FINISH_ADDR = 16'h03FE;
    localparam [15:0] FINISH_DATA = 16'hCAFE;

    reg clk;
    reg rst;
    reg cpu_en;

    reg [9:0] prog_pc;
    reg [31:0] prog_data;
    reg prog_cmd_ready;

    wire [15:0] mem_addr_r;
    wire [15:0] mem_addr_w;
    wire [15:0] mem_data_w;
    reg [15:0] mem_data_r;

    wire mem_re;
    wire mem_we;

    reg [31:0] program_words [0:1023];
    reg [15:0] data_memory [0:1023];

    reg run;
    reg done;

    integer TESTS;
    integer PASSED;
    integer cycle;
    integer raw_rf_cycles;
    integer raw_mem_cycles;
    integer cancelled_ex;
    integer i;

    reg fill_seen;
    reg [3:0] branch_seen;

    // Метки команд нужны только наблюдателю TB.
    // Они повторяют перемещение инструкций, но не управляют CPU.
    reg [9:0] pc_d;
    reg [9:0] pc_ex;
    reg [9:0] pc_wb;

    reg [31:0] op_ex;
    reg [31:0] op_wb;

    reg valid_ex;
    reg valid_wb;

    reg [9:0] expected_pc;
    reg [31:0] saved_op_d;

    reg saved_stall;
    reg saved_jump;

    // Эти сигналы удобно добавлять в Wave.
    wire [9:0] pc_f;

    wire [31:0] op_f;
    wire [31:0] op_d;

    wire [4:0] cmd_f;
    wire [4:0] cmd_d;
    wire [4:0] cmd_ex;
    wire [4:0] cmd_wb;

    wire valid_d;
    wire stall_d;
    wire raw_rf;
    wire raw_mem;
    wire jump_taken;

    wire [1:0] delay_counter;
    wire cancel_wb;

    wire drop_f;
    wire drop_d;
    wire drop_ex;

    wire [31:0] name_f;
    wire [31:0] name_d;
    wire [31:0] name_ex;
    wire [31:0] name_wb;


    CPU #(
        .PROG_INIT_FILE("")
    ) DUT (
        .clk(clk),
        .rst_inp(rst),

        .prog_pc(prog_pc),
        .prog_data(prog_data),
        .cpu_en(cpu_en),
        .prog_cmd_ready(prog_cmd_ready),

        .mem_addr_r(mem_addr_r),
        .mem_addr_w(mem_addr_w),
        .mem_data_w(mem_data_w),
        .mem_data_r(mem_data_r),
        .mem_re(mem_re),
        .mem_we(mem_we),

        .need()
    );


    assign pc_f = DUT.pc;

    assign op_f = program_words[pc_f];
    assign op_d = DUT.op_data;

    assign cmd_f = op_f[31:27];
    assign cmd_d = DUT.cmd;
    assign cmd_ex = DUT.cmd_ex;
    assign cmd_wb = DUT.cmd_wb;

    assign valid_d = DUT.valid_d;
    assign stall_d = DUT.stall_d;
    assign raw_rf = DUT.raw_rf;
    assign raw_mem = DUT.raw_mem;
    assign jump_taken = DUT.jump_taken;

    assign delay_counter = DUT.delay_counter;
    assign cancel_wb = DUT.cancel_wb;

    // На фронте перехода текущие Fetch/Decode относятся к неверному пути.
    // При delay_counter = 2 в Decode ещё находится неверная команда.
    assign drop_f = jump_taken;
    assign drop_d = jump_taken || (delay_counter == 2'd2);
    assign drop_ex = (delay_counter != 2'd0);

    assign name_f = command_name(cmd_f);
    assign name_d = valid_d ? command_name(cmd_d) : "----";
    assign name_ex = valid_ex ? command_name(cmd_ex) : "----";
    assign name_wb = valid_wb ? command_name(cmd_wb) : "----";


    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end


    function [31:0] instruction;

        input [4:0] command;
        input [4:0] arg1;
        input [4:0] arg2;
        input [15:0] arg3;

        begin
            instruction = {
                command,
                arg1,
                arg2,
                arg3,
                1'b0
            };
        end

    endfunction


    function [31:0] command_name;

        input [4:0] command;

        begin
            case (command)
                5'd0:  command_name = "NOPE";
                5'd1:  command_name = " MOV";
                5'd2:  command_name = " LTM";
                5'd3:  command_name = " MTR";
                5'd4:  command_name = "MTRI";
                5'd5:  command_name = " RTM";
                5'd6:  command_name = "RTMI";
                5'd7:  command_name = " ADD";
                5'd8:  command_name = " SUB";
                5'd9:  command_name = " AND";
                5'd10: command_name = "  OR";
                5'd11: command_name = " XOR";
                5'd12: command_name = " SHL";
                5'd13: command_name = " SHR";
                5'd14: command_name = " JMP";
                5'd15: command_name = "JMPC";
                5'd16: command_name = "JMPL";
                5'd17: command_name = "HOLD";

                default:
                    command_name = "????";
            endcase
        end

    endfunction


    task check;

        input condition;
        input [8*100-1:0] message;

        begin
            if (condition !== 1'b1) begin
                $display("");
                $display("FAIL: cycle=%0d; %0s", cycle, message);
                $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
                $finish;
            end
        end

    endtask


    task test_case;

        input condition;
        input [8*100-1:0] message;

        begin
            TESTS = TESTS + 1;
            check(condition, message);
            PASSED = PASSED + 1;

            $display("PASS %0d: %0s", TESTS, message);
        end

    endtask


    task print_stage;

        input valid;
        input cancelled;
        input [9:0] address;
        input [4:0] command;
        input [31:0] word;

        begin
            if (!valid)
                $write(" --- ---- -- -------- | ");
            else
                $write("%s%03h %4s %02h %08h | ",
                       cancelled ? "x" : " ",
                       address, command_name(command), command, word);
        end

    endtask


    // Синхронная память данных - окружение проверяемого CPU.
    // Чтение занимает один фронт, как у используемой в проекте BRAM.
    always @(posedge clk) begin
        if (rst) begin
            mem_data_r <= 16'd0;
            done <= 1'b0;
        end
        else if (cpu_en) begin

            if (mem_re)
                mem_data_r <= data_memory[mem_addr_r[9:0]];

            if (mem_we) begin
                data_memory[mem_addr_w[9:0]] <= mem_data_w;

                if ((mem_addr_w == FINISH_ADDR) &&
                    (mem_data_w == FINISH_DATA))
                    done <= 1'b1;
            end
        end
    end


    // Строка таблицы описывает состояние ПЕРЕД текущим фронтом:
    // показанные команды сейчас выполняют действия своих стадий.
    always @(posedge clk) begin
        if (!run) begin
            cycle = 0;
            raw_rf_cycles = 0;
            raw_mem_cycles = 0;
            cancelled_ex = 0;

            fill_seen = 1'b0;
            branch_seen = 4'd0;

            pc_d <= 10'd0;
            pc_ex <= 10'd0;
            pc_wb <= 10'd0;

            op_ex <= 32'd0;
            op_wb <= 32'd0;

            valid_ex <= 1'b0;
            valid_wb <= 1'b0;
        end
        else begin
            cycle = cycle + 1;

            check(
                ((stall_d === 1'b0) || (stall_d === 1'b1)) &&
                ((jump_taken === 1'b0) || (jump_taken === 1'b1)),
                "Unknown pipeline control"
            );

            // Проверяем, что подписи наблюдателя совпадают
            // с настоящими кодами команд внутри CPU.
            if (valid_ex)
                check(cmd_ex === op_ex[31:27],
                      "EX instruction tracking mismatch");

            if (valid_wb)
                check(cmd_wb === op_wb[31:27],
                      "WB instruction tracking mismatch");

            $write("%3d | ", cycle);

            print_stage(1'b1, drop_f, pc_f, cmd_f, op_f);
            print_stage(valid_d, drop_d, pc_d, cmd_d, op_d);
            print_stage(valid_ex, drop_ex, pc_ex, cmd_ex, op_ex);
            print_stage(valid_wb, cancel_wb, pc_wb, cmd_wb, op_wb);

            $display("S=%b RF=%b MEM=%b J=%b DEL=%0d CW=%b",
                     stall_d, raw_rf, raw_mem, jump_taken,
                     delay_counter, cancel_wb);

            // Четыре независимые команды одновременно
            // занимают четыре последовательные стадии.
            if (valid_d && valid_ex && valid_wb &&
                (pc_f == 10'd3) &&
                (pc_d == 10'd2) &&
                (pc_ex == 10'd1) &&
                (pc_wb == 10'd0))
                fill_seen = 1'b1;

            if (stall_d && raw_rf) begin
                raw_rf_cycles = raw_rf_cycles + 1;

                $display(
                    "    RAW RF: Fetch/Decode hold; EX receives NOPE"
                );
            end

            if (stall_d && raw_mem) begin
                raw_mem_cycles = raw_mem_cycles + 1;

                $display(
                    "    RAW MEM: load waits for the older store"
                );
            end

            if (valid_ex && drop_ex)
                cancelled_ex = cancelled_ex + 1;

            saved_stall = stall_d;
            saved_jump = jump_taken;
            saved_op_d = op_d;

            if (jump_taken) begin
                if (cmd_ex == JMP)
                    expected_pc = DUT.reg_a[9:0];
                else
                    expected_pc = DUT.reg_c[9:0];

                $display(
                    "    JUMP: PC %0d -> %0d; younger instructions cancelled",
                    pc_f, expected_pc
                );
            end
            else if (stall_d)
                expected_pc = pc_f;
            else
                expected_pc = pc_f + 10'd1;

            // Проверяем конкретные переходы нашей программы.
            if (valid_ex && !drop_ex) begin
                case (pc_ex)
                    10'd10: begin
                        check(jump_taken, "JMPC must be taken");
                        branch_seen[0] = 1'b1;
                    end

                    10'd14: begin
                        check(jump_taken, "First JMPL must be taken");
                        branch_seen[1] = 1'b1;
                    end

                    10'd18: begin
                        check(!jump_taken,
                              "Second JMPL must not be taken");

                        branch_seen[2] = 1'b1;

                        $display(
                            "    NO JUMP: R1 >= R2; sequential execution"
                        );
                    end

                    10'd20: begin
                        check(jump_taken, "JMP must be taken");
                        branch_seen[3] = 1'b1;
                    end
                endcase
            end

            if (cancel_wb)
                check(mem_we === 1'b0,
                      "Cancelled WB issued a memory write");

            if (mem_re)
                check(mem_addr_r < 16'd1024,
                      "Read outside the test memory");

            // По неверному пути расположены записи в 0021.
            // Они вообще не должны доходить до памяти.
            if (mem_we) begin
                case (mem_addr_w)
                    16'h0020:
                        check(mem_data_w === 16'd10,
                              "Incorrect data stored after RAW");

                    FINISH_ADDR:
                        check(mem_data_w === FINISH_DATA,
                              "Incorrect finish marker");

                    default:
                        check(1'b0, "Unexpected memory write");
                endcase

                $display("    WRITE: MEM[%04h] = %04h",
                         mem_addr_w, mem_data_w);
            end

            // Повторяем только перемещение подписей команд.
            // При stall команда Decode сохраняется,
            // а в Execute появляется пустая ступень.
            if (!stall_d)
                pc_d <= pc_f;

            if (stall_d || !valid_d) begin
                valid_ex <= 1'b0;
                op_ex <= 32'd0;
            end
            else begin
                valid_ex <= 1'b1;
                pc_ex <= pc_d;
                op_ex <= op_d;
            end

            valid_wb <= valid_ex;
            pc_wb <= pc_ex;
            op_wb <= op_ex;

            // Проверяем результат фронта после обновления регистров DUT.
            #1;

            check(pc_f === expected_pc,
                  "PC increment, hold or redirection failed");

            if (saved_stall) begin
                check(op_d === saved_op_d,
                      "Decode instruction changed during RAW stall");

                check(cmd_ex === NOPE,
                      "RAW stall did not insert NOPE into EX");
            end

            if (saved_jump)
                check(delay_counter === 2'd2,
                      "Jump did not start instruction cancellation");
        end
    end


    initial begin
        rst = 1'b1;
        cpu_en = 1'b0;

        prog_pc = 10'd0;
        prog_data = 32'd0;
        prog_cmd_ready = 1'b0;

        run = 1'b0;

        TESTS = 0;
        PASSED = 0;

        for (i = 0; i < 1024; i = i + 1) begin
            program_words[i] = instruction(NOPE, 0, 0, 0);
            data_memory[i] = 16'd0;
        end

        // 1. Независимые команды: видны ступеньки конвейера.
        program_words[0] = instruction(LTM, 1, 0, 16'd10);
        program_words[1] = instruction(LTM, 2, 0, 16'd3);
        program_words[2] = instruction(LTM, 3, 0, 16'd100);
        program_words[3] = instruction(LTM, 4, 0, 16'd200);

        // 2. Зависимости по RF, затем store -> load.
        // Для ADD/SUB третий аргумент содержит номер R3.
        program_words[4] = instruction(ADD, 5, 1, 16'd2);
        program_words[5] = instruction(SUB, 6, 5, 16'd2);
        program_words[6] = instruction(RTM, 6, 0, 16'h0020);
        program_words[7] = instruction(MTR, 7, 0, 16'h0020);
        program_words[8] = instruction(ADD, 8, 7, 16'd2);

        // 3. Сравнение зависит от предыдущей загрузки R9
        // R8 = 13, R9 = 13: переход на 14 должен состояться.
        program_words[9] = instruction(LTM, 9, 0, 16'd13);
        program_words[10] = instruction(JMPC, 8, 9, 16'd14);

        // Эти команды должны быть отменены
        program_words[11] = instruction(RTM, 4, 0, 16'h0021);
        program_words[12] = instruction(LTM, 4, 0, 16'hDEAD);
        program_words[13] = instruction(JMP, 0, 0, 16'd13);

        // R2 < R1: переход на 18 должен состояться
        program_words[14] = instruction(JMPL, 2, 1, 16'd18);

        program_words[15] = instruction(RTM, 4, 0, 16'h0021);
        program_words[16] = instruction(LTM, 4, 0, 16'hDEAD);
        program_words[17] = instruction(JMP, 0, 0, 16'd17);

        // R1 < R2 неверно: продолжаем с адреса 19
        program_words[18] = instruction(JMPL, 1, 2, 16'd22);
        program_words[19] = instruction(LTM, 10, 0, 16'hBEEF);
        program_words[20] = instruction(JMP, 0, 0, 16'd24);

        program_words[21] = instruction(RTM, 4, 0, 16'h0021);
        program_words[22] = instruction(LTM, 4, 0, 16'hDEAD);
        program_words[23] = instruction(JMP, 0, 0, 16'd23);

        // Завершение через обычную запись CPU в память
        program_words[24] = instruction(LTM, 11, 0, FINISH_DATA);
        program_words[25] = instruction(RTM, 11, 0, FINISH_ADDR);
        program_words[26] = instruction(JMP, 0, 0, 16'd26);

        repeat (3) @(negedge clk);
        rst = 1'b0;

        // Программу загружаем штатным интерфейсом.
        for (i = 0; i < PROGRAM_LENGTH; i = i + 1) begin
            @(negedge clk);

            prog_pc = i[9:0];
            prog_data = program_words[i];
            prog_cmd_ready = 1'b1;
        end

        @(negedge clk);

        prog_cmd_ready = 1'b0;
        cpu_en = 1'b1;
        run = 1'b1;

        $display("");
        $display("Cell: [x]PC(hex) NAME CMD(hex) INSTRUCTION(hex)");
        $display("x = cancelled; ---- = bubble");
        $display("S=stall RF=raw_rf MEM=raw_mem J=jump_taken");
        $display("DEL=delay_counter CW=cancel_wb");
        $display("");
        $display(
            "CLK | FETCH                  | DECODE                 | EXECUTE                | WRITE BACK             | CONTROL"
        );

        for (i = 0; (i < 100) && (done !== 1'b1); i = i + 1)
            @(negedge clk);

        check(done === 1'b1, "Timeout: program did not finish");

        run = 1'b0;

        $display("");

        test_case(
            fill_seen &&
            (DUT.RF[1] === 16'd10) &&
            (DUT.RF[2] === 16'd3) &&
            (DUT.RF[3] === 16'd100),
            "1. Four independent instructions fill the pipeline"
        );

        test_case(
            (raw_rf_cycles > 0) &&
            (raw_mem_cycles > 0) &&
            (DUT.RF[5] === 16'd13) &&
            (DUT.RF[6] === 16'd10) &&
            (DUT.RF[7] === 16'd10) &&
            (DUT.RF[8] === 16'd13) &&
            (data_memory[32] === 16'd10),
            "2. RAW RF and RAW memory are resolved"
        );

        test_case(
            (branch_seen === 4'b1111) &&
            (cancelled_ex > 0) &&
            (DUT.RF[4] === 16'd200) &&
            (DUT.RF[10] === 16'hBEEF) &&
            (data_memory[33] === 16'd0),
            "3. PC redirection and younger instruction cancellation"
        );

        $display("");
        $display("Cycles=%0d RAW_RF=%0d RAW_MEM=%0d CANCELLED_EX=%0d",
                 cycle, raw_rf_cycles, raw_mem_cycles, cancelled_ex);

        $display("TESTS=%0d PASSED=%0d", TESTS, PASSED);
        $finish;
    end

endmodule
