`timescale 1ns / 1ps

// Один обратный раунд. Сначала XOR с Ki, затем L в обратном направлении и S-1.
// Разрешение фиксирует результат на фронте. Между запусками результат удерживается.

module data_inverse_matrix_onecycle (
    input               clk,
    input               rst,
    input               data_round_enable,

    input       [127:0] data_input,
    input       [127:0] key_input,

    output reg  [127:0] data_output,
    output reg          data_round_done
);

    wire [127:0] data_after_key_xor = data_input ^ key_input;
    wire [127:0] data_after_inverse_l;
    wire [127:0] data_after_inverse_s;

    // ========== Комбинационный обратный раунд ==========

    l_inverse_matrix_comb inverse_linear_transform (
        .data_input(data_after_key_xor),
        .data_output(data_after_inverse_l)
    );

    kuz_inverse_sbox_comb substitution (
        .data_input(data_after_inverse_l),
        .data_output(data_after_inverse_s)
    );


    always @(posedge clk) begin
        if (rst) begin
            data_output     <= 128'b0;
            data_round_done <= 1'b0;
        end else begin
            data_round_done <= data_round_enable;

            if (data_round_enable)
                data_output <= data_after_inverse_s;
        end
    end

endmodule
