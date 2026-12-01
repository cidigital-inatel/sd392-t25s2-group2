// VERSÃO 6 - alterado:
//Campo             Largura
//Chave             104 bits
//Pacotes           32 bits
//Bytes             32 bits
//Duração           80 bits
//Packets/s         96 bits (ponto fixo para poder ser "sintetizável", 6 casas decimais para mostrar o valor correto)
//Bytes/s           96 bits (ponto fixo para poder ser "sintetizável", 6 casas decimais para mostrar o valor correto)
//Total             440 bits

module flow_finalizer_v6 (
    input  logic         clk,
    input  logic         rst,

    // Entrada recebida do Controller
    input  logic         fin_valid,
    input  logic [383:0] flow_entry,

    // Saida com as features calculadas
    output logic [439:0] feature_vector, 
    output logic         fin_done,
    output logic         rate_valid 
);

    // Campos extraidos do registro
    logic [103:0] flow_key;
    logic [31:0]  packet_count;
    logic [31:0]  byte_count;

    logic [79:0] first_timestamp;
    logic [79:0] last_timestamp;
    logic [79:0] duration;

    logic [47:0] first_seconds;
    logic [47:0] last_seconds;
    logic [31:0] first_nanoseconds;
    logic [31:0] last_nanoseconds;
    logic [47:0] duration_seconds;
    logic [31:0] duration_nanoseconds;

    // Novas funções para os cálculos de rendimento
    logic [79:0] duration_total_nanoseconds;
    logic [95:0] packets_per_second;
    logic [95:0] bytes_per_second;
    logic [95:0] packets_numerator;
    logic [95:0] bytes_numerator;
    logic [95:0] duration_denominator;
    logic        timestamp_valid_calc;
    logic        rate_valid_calc;

    // Controle de recebimento
    logic fin_seen;

    // --------------------------------------------------------
    // Extração dos campos do registro recebido e depois junção
	// na ordem redefinida
    // --------------------------------------------------------

    always_comb begin
        
        // Chave do fluxo: 104 bits
        flow_key = flow_entry[103:0];
        // Quantidade de pacotes: 32 bits
        packet_count = flow_entry[159:128];
        // Quantidade de bytes: 32 bits
        byte_count = flow_entry[191:160];
        // Timestamp inicial: 80 bits
        first_timestamp = flow_entry[271:192];
        // Timestamp final: 80 bits
        last_timestamp = flow_entry[367:288];
        
        // Timestamp: [79:32] segundos e [31:0] nanossegundos
        first_seconds     = first_timestamp[79:32];
        first_nanoseconds = first_timestamp[31:0];
        last_seconds      = last_timestamp[79:32];
        last_nanoseconds  = last_timestamp[31:0];

        
        timestamp_valid_calc =
            (first_nanoseconds < 32'd1000000000) &&
            (last_nanoseconds  < 32'd1000000000) &&
            ((last_seconds > first_seconds) ||
             ((last_seconds == first_seconds) &&
              (last_nanoseconds >= first_nanoseconds)));

        // Calcula a duracao considerando o emprestimo entre nanossegundos e segundos.
        if (timestamp_valid_calc) begin
            if (last_nanoseconds >= first_nanoseconds) begin
                duration_seconds      = last_seconds - first_seconds;
                duration_nanoseconds = last_nanoseconds - first_nanoseconds;
            end else begin
                duration_seconds      = last_seconds - first_seconds - 1'b1;
                duration_nanoseconds = 32'd1000000000 + last_nanoseconds - first_nanoseconds;
            end
        end else begin
            
            duration_seconds      = 48'd0;
            duration_nanoseconds = 32'd0;
        end

        duration = {duration_seconds, duration_nanoseconds};

        duration_total_nanoseconds =
            (duration_seconds * 80'd1000000000) + duration_nanoseconds;

        
        packets_numerator = packet_count * 96'd1000000000000000;
        bytes_numerator   = byte_count * 96'd1000000000000000;
        duration_denominator = {16'b0, duration_total_nanoseconds};

        packets_per_second = 96'd0;
        bytes_per_second   = 96'd0;
        rate_valid_calc    = 1'b0;

        if (timestamp_valid_calc && (duration_total_nanoseconds != 0)) begin
            packets_per_second = packets_numerator / duration_denominator;
            bytes_per_second   = bytes_numerator / duration_denominator;
            rate_valid_calc    = 1'b1;
        end
    end

    
    
    // ------------------------------------------------
    // Recepcao e confirmacao do registro
    // ------------------------------------------------
    always_ff @(posedge clk) begin

        if (rst) begin
            feature_vector <= '0;
            fin_done       <= 1'b0;
            rate_valid     <= 1'b0; 
            fin_seen       <= 1'b0;
        end else begin
            
            // fin_done e um pulso de um ciclo
            fin_done <= 1'b0;

            // Rearma quando fin_valid retornar a zero
            if (!fin_valid) begin
                fin_seen <= 1'b0;
            end
            
            // Processa somente uma vez enquanto fin_valid estiver ativo
            else if (!fin_seen) begin

                feature_vector <= {
                    flow_key,
                    packet_count,
                    byte_count,
                    duration,
                    packets_per_second,
                    bytes_per_second
                };

                fin_done   <= 1'b1;
                rate_valid <= rate_valid_calc; 
                fin_seen   <= 1'b1;
            end
        end
    end

endmodule
