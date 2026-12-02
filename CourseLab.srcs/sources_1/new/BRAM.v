module BRAM #(
    RAM_W = 7, // Размер слова
    RAM_D = 4, // Размер памяти
    INIT_FILE = "" // Необязательный начальный образ
)(
    input clk,
    input [$clog2(RAM_D) - 1 : 0] addra, addrb,
    input [RAM_W - 1 : 0] dina,
    input wea,
    input enb,
    output [RAM_W - 1 : 0] doutb
    );
    
    (* ram_style = "block" *)
    reg [RAM_W - 1 : 0] BRAM [0 : RAM_D - 1];
    reg [RAM_W - 1 : 0] ram_data;

    // Начальное содержимое входит в битстрим; обычная запись остаётся доступной.
    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, BRAM);
    end
    
    always@(posedge clk) begin
        if (wea) BRAM[addra] <= dina;
        if (enb) ram_data <= BRAM[addrb]; 
    end
    
    assign doutb = ram_data;
endmodule