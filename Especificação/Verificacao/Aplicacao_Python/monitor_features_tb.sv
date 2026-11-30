`timescale 1ns/1ps
// Monitor opcional para adicionar ao testbench existente, sem modificar o RTL.
// Instanciar junto ao Top e conectar clk, rst, fin_done e feature_vector.
module monitor_features_tb (
    input logic clk,
    input logic rst,
    input logic fin_done,
    input logic [247:0] feature_vector
);
    integer fd;
    initial begin
        fd = $fopen("features_observadas_hdl.mem", "w");
        if (!fd) $fatal(1, "Nao foi possivel criar features_observadas_hdl.mem");
    end
    // O pulso fin_done marca que feature_vector tem um vetor valido.
    always @(posedge clk) begin
        if (!rst && fin_done)
            $fdisplay(fd, "%062h", feature_vector);
    end
    final begin
        if (fd) $fclose(fd);
    end
endmodule
