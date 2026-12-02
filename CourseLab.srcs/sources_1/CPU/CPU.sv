`timescale 1ns / 1ps

module CPU #(
    parameter PROG_INIT_FILE = ""
)(
    input clk, rst_inp,
    input [9:0] prog_pc, // Адрес для программатора
    input [31:0] prog_data, // Данные от программатора
    input cpu_en, // Сигнал от программатора. 1 - CPU работает, 0 - Режим prog
    input prog_cmd_ready,
    output logic [15:0] mem_addr_r,
    output logic [15:0] mem_addr_w,
    output logic [15:0] mem_data_w,
    input logic [15:0] mem_data_r,
    output logic mem_re, mem_we,
    output need
);
    
    logic rst;
    assign rst = rst_inp | !cpu_en;
    
    logic [31:0] op_data; // Выходне данные операции на регистр
    logic [9:0] pc; // PC - адрес считываемой команды
    logic [15:0] RF [31:0];
    
    // Регистры аргументов команд
    logic [4:0] r1;
    logic[4:0] r2;
    logic [4:0] r3;
    logic [15:0] m1;
    logic [15:0] lit;
    logic [15:0] addr_to_jmp;
    
    // Регистры АЛУ в wire
    logic [15:0] wr_reg_a; 
    logic [15:0] wr_reg_b;
    logic [15:0] wr_reg_c;
    
    // Регистры АЛУ в reg для стадии ex
    logic [15:0] reg_a;
    logic [15:0] reg_b;
    logic [15:0] reg_c;
    logic [15:0] reg_res;
    
    // Регистры АЛУ в reg для стадии wb
    logic [15:0] reg_b_wb;
    logic [15:0] reg_c_wb;
    
    // Регистры для разрешения конфликта JMP;
    logic [1:0] delay_counter;
    logic cancel_wb; // С оттяжкой в 1 такт 
    
    // Регистры для разрешения конфликта RAW
    logic valid_d;

    logic reads_r1;
    logic reads_r2;
    logic reads_r3;

    logic writes_rf_ex;
    logic writes_rf_wb;

    logic raw_rf;
    logic raw_mem;
    logic jump_taken;
    logic stall_d;
    
    typedef enum logic [4:0] {
        NOPE, MOV, LTM, MTR, MTRI, RTM, RTMI, ADD, SUB,
        ANDI, ORI, XORI, SHL, SHR, JMP, JMPC, JMPL, HOLD
    } cmd_type;
    
    // cmd на каждой стадии (cmd - стадия decode)
    cmd_type cmd;
    cmd_type cmd_ex;
    cmd_type cmd_wb;
    
    
    // ------------------------------
    // RAW
    // ------------------------------
    
    // Функция для определения записи в RF
    function writes_rf;
        input [4:0] opcode;
    
        begin
            case (opcode)
                MOV, LTM, MTR, MTRI,
                ADD, SUB, ANDI, ORI, XORI,
                SHL, SHR: writes_rf = 1'b1;
    
                default: writes_rf = 1'b0;
            endcase
        end
    endfunction
    
    // Флаги чтения аргументов для каждой функции
    assign reads_r1 = (cmd == RTM)  || (cmd == RTMI) ||
                      (cmd == JMPC) || (cmd == JMPL);
    
    assign reads_r2 = (cmd == MOV)  || (cmd == MTRI) ||
                      (cmd == RTMI) || (cmd == ADD)  ||
                      (cmd == SUB)  || (cmd == ANDI) ||
                      (cmd == ORI)  || (cmd == XORI) ||
                      (cmd == SHL)  || (cmd == SHR)  ||
                      (cmd == JMPC) || (cmd == JMPL);
    
    assign reads_r3 = (cmd == ADD)  || (cmd == SUB) ||
                      (cmd == ANDI) || (cmd == ORI) ||
                      (cmd == XORI);
    
    // Учёт конфликта PC и типа команды
    assign writes_rf_ex = (delay_counter == 0) &&
                          writes_rf(cmd_ex);
    
    assign writes_rf_wb = !cancel_wb &&
                          writes_rf(cmd_wb);
    
    // Флаг возникновения конфликта RAW
    assign raw_rf =
        (writes_rf_ex &&
            ((reads_r1 && (r1 == reg_c[4:0])) ||
             (reads_r2 && (r2 == reg_c[4:0])) ||
             (reads_r3 && (r3 == reg_c[4:0])))) ||
    
        (writes_rf_wb &&
            ((reads_r1 && (r1 == reg_c_wb[4:0])) ||
             (reads_r2 && (r2 == reg_c_wb[4:0])) ||
             (reads_r3 && (r3 == reg_c_wb[4:0]))));
    
    // Флаг гипотетического возникновения проблемы
    // Здесь чтение памяти идёт после записи, которая происходит в момент ex/wb
    assign raw_mem =
        ((cmd == MTR) || (cmd == MTRI)) && (
            ((delay_counter == 0) && ((cmd_ex == RTM) || (cmd_ex == RTMI))) ||
            (!cancel_wb           && ((cmd_wb == RTM) || (cmd_wb == RTMI)))
        );
    
    // Сигнал совершения прыжка команды в ex/wb
    assign jump_taken =
        !rst && (delay_counter == 0) && (
            (cmd_ex == JMP) ||
            ((cmd_ex == JMPC) && (reg_a == reg_b)) ||
            ((cmd_ex == JMPL) && (reg_a < reg_b))
        );
    
    // Необходимо удерживание в decode
    assign stall_d =
        !rst && valid_d &&
        !jump_taken && (delay_counter == 0) &&
        (raw_rf || raw_mem);
    
    // Исправлено для WNS! Задаётся исходя из имеющихся значений
    always_comb begin // Комбинационные значения для чтения памяти
        mem_addr_r = m1;

        if (cmd == MTRI)
            mem_addr_r = RF[r2] + lit;

        mem_re = 1'b0;

        if (!rst && valid_d && !stall_d &&
            !jump_taken && (delay_counter != 2'd2)) begin

            case (cmd)
                MTR, MTRI:
                    mem_re = 1'b1;

                default:
                    mem_re = 1'b0;
            endcase
        end
    end
        
    always_comb // Комбинационные значения для записи в память
        case(cmd_wb)
            RTM, RTMI: begin
                mem_addr_w = reg_res;
                mem_data_w = reg_b_wb;
                mem_we = !rst && !cancel_wb;
            end
            default: begin
                mem_we = '0;
                mem_addr_w = '0;
                mem_data_w = '0;            
            end
        endcase
    
    
    // ------------------------------
    // Стадия 1 - fetch
    // ------------------------------
    // Характеризуется только подключением программатора и pc, op_data для чтения команды
    // Логика pc расписана в стадии 3, т.к. смена pc в cmd JMP, JMPC и JMPL происходит в ex
    
    always_ff @(posedge clk) // Сигнал для задержки PROG на 1 такт и установки значений
        if (rst)
            valid_d <= 1'b0;
        else
            valid_d <= 1'b1;
    
    BRAM# (
        .RAM_W(32),
        .RAM_D(1024),
        .INIT_FILE(PROG_INIT_FILE)
    ) PROG (
        .clk(clk),
        .addra(prog_pc),
        .addrb(pc),
        .dina(prog_data),
        .wea(!cpu_en && prog_cmd_ready),
        .enb(!rst && !stall_d),
        .doutb(op_data)
    ); 
    
    // ------------------------------
    // Стадия 2 - Decodeв
    // ------------------------------
    
    always_comb begin
        cmd = cmd_type'(op_data[31:27]);
        r1 = op_data[26:22];
        r2 = op_data[21:17];
        r3 = op_data[5:1];
        lit = op_data[16:1];
        m1 = op_data[16:1];
        addr_to_jmp = op_data[16:1];
    end

    always_comb   // Комбинационная установка reg_a
        case (cmd)
            JMPL, JMPC: wr_reg_a = RF[r1];
            MOV, MTRI, RTMI, ADD, SUB, ANDI , ORI, XORI, SHL, SHR: wr_reg_a = RF[r2];
            JMP, LTM: wr_reg_a = lit;
            MTR, RTM: wr_reg_a = m1;
            default: wr_reg_a = '0;
        endcase
    
    always_comb  // Комбинационная установка reg_b
        case (cmd)
            RTM, RTMI: wr_reg_b = RF[r1];
            JMPC, JMPL: wr_reg_b = RF[r2];
            ADD, SUB, ANDI, ORI, XORI: wr_reg_b = RF[r3];
            MTRI, SHL, SHR: wr_reg_b = lit;
            default: wr_reg_b = '0;
        endcase
    
    always_comb // Комбинационная установка reg_c
        case(cmd)
            JMPC, JMPL, RTMI: wr_reg_c = lit;
            MOV, LTM, MTR, MTRI, ADD, SUB, ANDI, ORI, XORI, SHL, SHR: wr_reg_c = r1;
            default: wr_reg_c = '0;
        endcase
    
    always_ff @(posedge clk) begin // Установка регистров reg_a, reg_b, reg_c
        if (rst) begin
            reg_a <= 16'd0;
            reg_b <= 16'd0;
            reg_c <= 16'd0;
            cmd_ex <= NOPE;
        end
        else if (stall_d || !valid_d) begin
            cmd_ex <= NOPE; // Передаём в cmd_ex пустую команду для оттягивания текущей
        end
        else begin
            reg_a <= wr_reg_a;
            reg_b <= wr_reg_b;
            reg_c <= wr_reg_c;
            cmd_ex <= cmd;
        end
    end
            
            
    // ------------------------------
    //  Стадия 3 - Execute
    // ------------------------------

    
    always_ff @(posedge clk) // Логика регистра резульатов в зависимости от команды
        if (delay_counter == '0)
            case(cmd_ex)
                MOV, LTM, RTM: reg_res <= reg_a;
                MTR, MTRI: reg_res <= mem_data_r;
                RTMI: reg_res <= (reg_a + reg_c);
                ADD: reg_res <= reg_a + reg_b;
                SUB: reg_res <= reg_a - reg_b;
                ANDI: reg_res <= reg_a & reg_b;
                XORI: reg_res <= reg_a ^ reg_b;
                ORI: reg_res <= reg_a | reg_b;
                SHL: reg_res <= reg_a << 1;
                SHR: reg_res <= reg_a >> 1;
            endcase
        
        
    always_ff @(posedge clk) // Перенос значений reg_c в стадию wb
        if (rst) 
            reg_c_wb <= '0;
        else
            reg_c_wb <= reg_c;           
    
    always_ff @(posedge clk) // Перенос значений reg_b в стадию wb
        if (rst) 
            reg_b_wb <= '0;
        else
            reg_b_wb <= reg_b; 
    
    always_ff @(posedge clk) // Логика переключения pc
        if (rst)
            pc <= '0;
        else if (jump_taken)
            if (cmd_ex == JMP)
                pc <= reg_a[9:0];
            else
                pc <= reg_c[9:0];
        else if (!stall_d)
            pc <= pc + 10'd1;
    
    always_ff @(posedge clk) // Логика переключения delay_counter
        if (rst)
            delay_counter <= '0;
        else if (jump_taken)
            delay_counter <= 2'd2;
        else if (delay_counter != 0)
            delay_counter <= delay_counter - 2'd1;
        else
            delay_counter <= 2'd0;
            
    // ------------------------------
    //  Стадия 4 - Write Back
    // ------------------------------
    // Логика записи в MEM реализована до стадий при подключении
    
    always_ff @(posedge clk) // Смещённые cancel_wb на 1 так относительно delay_counter
        if (rst)
            cancel_wb <= 1'b0;
        else
            cancel_wb <= (delay_counter != 0);
    
    always_ff @(posedge clk)
        if (rst)
            cmd_wb <= NOPE;
         else
            cmd_wb <= cmd_ex;
    
    always_ff @(posedge clk)
        if (!rst & cancel_wb == '0)
            case(cmd_wb)
                MOV, LTM, MTR, MTRI, ADD, SUB, ANDI, ORI, XORI, SHL, SHR: RF[reg_c_wb[4:0]] <= reg_res;
                default: RF[reg_c_wb[4:0]] <= RF[reg_c_wb[4:0]];
            endcase
      
endmodule
