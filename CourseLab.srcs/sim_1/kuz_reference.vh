    localparam [1279:0] RFC_KEYS = {
        128'h8899aabbccddeeff0011223344556677, 128'hfedcba98765432100123456789abcdef,
        128'hdb31485315694343228d6aef8cc78c44, 128'h3d4553d8e9cfec6815ebadc40a9ffd04,
        128'h57646468c44a5e28d3e59246f429f1ac, 128'hbd079435165c6432b532e82834da581b,
        128'h51e640757e8745de705727265a0098b1, 128'h5a7925017b9fdd3ed72a91a22286f984,
        128'hbb44e25378c73123a5f32f73cdb6e517, 128'h72e9dd7416bcf45b755dbaa88e4a4043
    };
    localparam [127:0] COEFFICIENTS = 128'h94208510c2c001fb01c0c21085209401;
    // Таблица S: каждый фрагмент содержит 16 последовательных значений.
    localparam [2047:0] PI = {
        128'hfceedd11cf6e3116fbc4fada23c5044d,
        128'he977f0db932e99ba1736f1bb14cd5fc1,
        128'hf918655ae25cef21811c3c428b018e4f,
        128'h058402aee36a8fa0060bed987fd4d31f,
        128'heb342c51eac848abf22a68a2fd3acecc,
        128'hb5700e56080c7612bf7213479cb75d87,
        128'h15a19629107b9ac7f391786f9d9eb2b1,
        128'h3275193dff358a7e6d54c680c3bd0d57,
        128'hdff524a93ea843c9d779d6f67c22b903,
        128'he00fecde7a94b0bcdce828504e330a4a,
        128'ha79760731e0062441ab83882649f2641,
        128'had454692275e552f8ca3a57d69d5953b,
        128'h0758b34086ac1df730376be488d9e789,
        128'he11b83494c3ff8fe8d53aa90cad88561,
        128'h207167a42d2b095bcb9b25d0bee56c52,
        128'h59a674d2e6f4b4c0d166afc2394b63b6
    };

    // Независимое умножение: произведение без переносов и полиномиальное деление.
    function [7:0] ref_multiply;
        input [7:0] a;
        input [7:0] b;
        reg [15:0] product;
        integer j;
        begin
            product = 0;
            for (j = 0; j < 8; j = j + 1)
                if (b[j]) product = product ^ ({8'b0, a} << j);
            for (j = 14; j >= 8; j = j - 1)
                if (product[j]) product = product ^ (16'h01c3 << (j - 8));
            ref_multiply = product[7:0];
        end
    endfunction

    function [127:0] ref_linear;
        input [127:0] value;
        reg [127:0] block_value;
        reg [7:0] feedback;
        integer step;
        integer byte_index;
        begin
            block_value = value;
            for (step = 0; step < 16; step = step + 1) begin
                feedback = 0;
                for (byte_index = 0; byte_index < 16; byte_index = byte_index + 1)
                    feedback = feedback ^ ref_multiply(block_value[127-8*byte_index -: 8], COEFFICIENTS[127-8*byte_index -: 8]);
                block_value = {feedback, block_value[127:8]};
            end
            ref_linear = block_value;
        end
    endfunction

    function [127:0] ref_lsx;
        input [127:0] value;
        input [127:0] key;
        reg [127:0] transformed;
        integer j;
        begin
            transformed = value ^ key;
            for (j = 0; j < 16; j = j + 1)
                transformed[127-8*j -: 8] = PI[2047-8*transformed[127-8*j -: 8] -: 8];
            ref_lsx = ref_linear(transformed);
        end
    endfunction

    // Эталон: разворачивает key в expected_keys и шифрует plaintext в ciphertext.

    function [127:0] reference_block;
        input [127:0] value;
        reg [127:0] v;
        integer i;
        begin
            v=value;
            for(i=0;i<9;i=i+1) v=ref_lsx(v,RFC_KEYS[1279-128*i -:128]);
            reference_block=v^RFC_KEYS[127:0];
        end
    endfunction
    function [127:0] plain_block;
        input integer i;
        begin plain_block=128'h1122334455667700ffeeddccbbaa9988 ^ i; end
    endfunction
