`timescale 1ns/1ps

// Controller com cache de uma entrada para a Flow Table.
//
// Cache:
//   - Armazena W0..W12 (13 palavras de 32 bits).
//   - CACHE HIT: mesmo hash_index e mesma flow_key -> atualiza registradores.
//   - CACHE MISS de indice: faz write-back das palavras dirty e busca W0..W12.
//   - COLLISION: mesmo hash_index, chave diferente -> descarta o pacote.
//   - pcap_done: faz write-back antes de iniciar a varredura.
//
// Interface externa mantida.
// Protocolo de entrada mantido: hash_valid sem ready/FIFO.
// Um pacote so e capturado em IDLE; depois o Controller espera hash_valid=0.
//
// Observacao: write-back e FETCH sao sequenciais nesta versao. A Flow Table
// fornecida tem portas separadas de leitura/escrita, mas a sobreposicao sera
// adicionada apos validar esta versao funcional.

module controller #(
    parameter bit INVALIDATE_AFTER_SEND = 1'b1,
    parameter int SCAN_ENTRIES          = 65536
) (
    input  logic         clk,
    input  logic         rst,

    input  logic [15:0]  hash_index,
    input  logic [103:0] flow_key,
    input  logic [15:0]  packet_length,
    input  logic [79:0]  timestamp,
    input  logic         hash_valid,

    output logic         rd_en,
    output logic [19:0]  rd_addr,
    input  logic [31:0]  rd_data,
    input  logic         rd_valid,

    output logic         wr_en,
    output logic [19:0]  wr_addr,
    output logic [31:0]  wr_data,
    input  logic         wr_done,

    output logic [383:0] flow_entry,
    output logic         fin_valid,
    input  logic         fin_done,

    input  logic         pcap_done
);

    // Sinais internos mantidos para compatibilidade com testbenches.
    logic [1:0] lookup_result;      // 01 MISS, 10 HIT, 11 COLLISION
    logic       lookup_done;        // pulso de 1 ciclo por pacote
    logic       scan_done;          // pulso de 1 ciclo ao fim da varredura
    (* keep = "true" *) logic [31:0] collision_count;

    localparam logic [1:0] RESULT_NONE      = 2'b00;
    localparam logic [1:0] RESULT_MISS      = 2'b01;
    localparam logic [1:0] RESULT_HIT       = 2'b10;
    localparam logic [1:0] RESULT_COLLISION = 2'b11;

    typedef enum logic [4:0] {
        IDLE,
        DECIDE,
        FETCH_REQ,
        FETCH_WAIT,
        CLASSIFY,
        FLUSH_FIND,
        FLUSH_REQ,
        FLUSH_WAIT,
        WAIT_VALID_LOW,
        SCAN_V_REQ,
        SCAN_V_WAIT,
        SCAN_R_REQ,
        SCAN_R_WAIT,
        SCAN_SEND,
        SCAN_ACK_LOW,
        SCAN_INV_REQ,
        SCAN_INV_WAIT,
        SCAN_NEXT
    } state_t;

    state_t state;

    // Dados capturados do pacote. Permanecem estaveis durante o processamento.
    logic [15:0]  req_index;
    logic [103:0] req_key;
    logic [15:0]  req_length;
    logic [79:0]  req_timestamp;

    // Cache de uma entrada: W0..W12.
    logic         cache_valid;
    logic [15:0]  cache_index;
    logic [415:0] cache_data;
    logic [12:0]  cache_dirty_mask;

    logic [3:0]   word_index;
    logic [3:0]   flush_word;
    logic [15:0]  scan_idx;

    logic         scan_req;
    logic         pcap_done_q;
    logic         flush_for_scan;

    wire start = (state == IDLE) && hash_valid;

    wire [103:0] cache_key = {
        cache_data[4*32 +: 8],
        cache_data[3*32 +: 32],
        cache_data[2*32 +: 32],
        cache_data[1*32 +: 32]
    };

    assign fin_valid = (state == SCAN_SEND);

    // ------------------------------------------------------------
    // Interface da Flow Table
    // ------------------------------------------------------------
    always_comb begin
        rd_en   = 1'b0;
        rd_addr = {req_index, word_index};

        wr_en   = 1'b0;
        wr_addr = {cache_index, flush_word};
        wr_data = cache_data[flush_word*32 +: 32];

        case (state)
            FETCH_REQ: begin
                rd_en   = 1'b1;
                rd_addr = {req_index, word_index};
            end

            SCAN_V_REQ: begin
                rd_en   = 1'b1;
                rd_addr = {scan_idx, 4'd0};
            end

            SCAN_R_REQ: begin
                rd_en   = 1'b1;
                rd_addr = {scan_idx, word_index};
            end

            FLUSH_REQ: begin
                wr_en   = 1'b1;
                wr_addr = {cache_index, flush_word};
                wr_data = cache_data[flush_word*32 +: 32];
            end

            SCAN_INV_REQ: begin
                wr_en   = 1'b1;
                wr_addr = {scan_idx, 4'd0};
                wr_data = 32'b0;
            end

            default: begin
                // Sem transacao neste estado.
            end
        endcase
    end

    // ------------------------------------------------------------
    // Captura do pacote
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            req_index     <= '0;
            req_key       <= '0;
            req_length    <= '0;
            req_timestamp <= '0;
        end else if (start) begin
            req_index     <= hash_index;
            req_key       <= flow_key;
            req_length    <= packet_length;
            req_timestamp <= timestamp;
        end
    end

    // ------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state            <= IDLE;

            lookup_result    <= RESULT_NONE;
            lookup_done      <= 1'b0;
            scan_done        <= 1'b0;
            collision_count  <= 32'd0;

            cache_valid      <= 1'b0;
            cache_index      <= 16'd0;
            cache_data       <= '0;
            cache_dirty_mask <= 13'd0;

            word_index       <= 4'd0;
            flush_word       <= 4'd0;
            scan_idx         <= 16'd0;

            scan_req         <= 1'b0;
            pcap_done_q      <= 1'b0;
            flush_for_scan   <= 1'b0;

            flow_entry       <= '0;
        end else begin
            lookup_done <= 1'b0;
            scan_done   <= 1'b0;
            pcap_done_q <= pcap_done;

            // Memoriza a borda de subida de pcap_done mesmo se estiver ocupado.
            if (pcap_done && !pcap_done_q)
                scan_req <= 1'b1;

            case (state)

                // ------------------------------------------------
                // IDLE: pacote tem prioridade sobre pedido de scan.
                // ------------------------------------------------
                IDLE: begin
                    if (start) begin
                        lookup_result <= RESULT_NONE;
                        state         <= DECIDE;
                    end else if (scan_req) begin
                        scan_req       <= 1'b0;
                        flush_for_scan <= 1'b1;

                        if (cache_valid && (|cache_dirty_mask)) begin
                            flush_word <= 4'd0;
                            state      <= FLUSH_FIND;
                        end else begin
                            cache_valid <= 1'b0;
                            scan_idx    <= 16'd0;
                            word_index  <= 4'd0;
                            state       <= SCAN_V_REQ;
                        end
                    end
                end

                // ------------------------------------------------
                // DECIDE: verifica se o pacote pertence a linha em cache.
                // ------------------------------------------------
                DECIDE: begin
                    if (cache_valid && (cache_index == req_index)) begin
                        if (cache_key == req_key) begin
                            // CACHE HIT: nenhuma leitura/escrita na Flow Table.
                            cache_data[5*32 +: 32]  <= cache_data[5*32 +: 32] + 32'd1;
                            cache_data[6*32 +: 32]  <= cache_data[6*32 +: 32] + {16'b0, req_length};
                            cache_data[10*32 +: 32] <= req_timestamp[31:0];
                            cache_data[11*32 +: 32] <= req_timestamp[63:32];
                            cache_data[12*32 +: 32] <= {16'b0, req_timestamp[79:64]};

                            cache_dirty_mask <= cache_dirty_mask |
                                                13'h1C60;

                            // flow_entry apresenta o registro atualizado.
                            flow_entry[31:0]    <= cache_data[1*32 +: 32];
                            flow_entry[63:32]   <= cache_data[2*32 +: 32];
                            flow_entry[95:64]   <= cache_data[3*32 +: 32];
                            flow_entry[127:96]  <= cache_data[4*32 +: 32];
                            flow_entry[159:128] <= cache_data[5*32 +: 32] + 32'd1;
                            flow_entry[191:160] <= cache_data[6*32 +: 32] + {16'b0, req_length};
                            flow_entry[223:192] <= cache_data[7*32 +: 32];
                            flow_entry[255:224] <= cache_data[8*32 +: 32];
                            flow_entry[287:256] <= cache_data[9*32 +: 32];
                            flow_entry[319:288] <= req_timestamp[31:0];
                            flow_entry[351:320] <= req_timestamp[63:32];
                            flow_entry[383:352] <= {16'b0, req_timestamp[79:64]};

                            lookup_result <= RESULT_HIT;
                            lookup_done   <= 1'b1;
                            state         <= WAIT_VALID_LOW;
                        end else begin
                            // Mesmo indice, chave diferente: colisao.
                            lookup_result <= RESULT_COLLISION;
                            if (collision_count != 32'hFFFFFFFF)
                                collision_count <= collision_count + 1'b1;
                            lookup_done <= 1'b1;
                            state       <= WAIT_VALID_LOW;
                        end
                    end else begin
                        // Novo indice: descarrega a linha anterior se estiver dirty.
                        if (cache_valid && (|cache_dirty_mask)) begin
                            flush_for_scan <= 1'b0;
                            flush_word     <= 4'd0;
                            state          <= FLUSH_FIND;
                        end else begin
                            cache_valid <= 1'b0;
                            word_index  <= 4'd0;
                            state       <= FETCH_REQ;
                        end
                    end
                end

                // ------------------------------------------------
                // FETCH: le W0..W12, uma palavra por transacao.
                // ------------------------------------------------
                FETCH_REQ: begin
                    state <= FETCH_WAIT;
                end

                FETCH_WAIT: begin
                    if (rd_valid) begin
                        cache_data[word_index*32 +: 32] <= rd_data;

                        if (word_index == 4'd12) begin
                            cache_index <= req_index;
                            cache_valid <= 1'b1;
                            state       <= CLASSIFY;
                        end else begin
                            word_index <= word_index + 1'b1;
                            state      <= FETCH_REQ;
                        end
                    end
                end

                // ------------------------------------------------
                // CLASSIFY: classifica a linha que acabou de ser buscada.
                // ------------------------------------------------
                CLASSIFY: begin
                    if (!cache_data[0]) begin
                        // MISS: cria registro novo em cache.
                        cache_data[0*32 +: 32]  <= 32'd1;
                        cache_data[1*32 +: 32]  <= req_key[31:0];
                        cache_data[2*32 +: 32]  <= req_key[63:32];
                        cache_data[3*32 +: 32]  <= req_key[95:64];
                        cache_data[4*32 +: 32]  <= {24'b0, req_key[103:96]};
                        cache_data[5*32 +: 32]  <= 32'd1;
                        cache_data[6*32 +: 32]  <= {16'b0, req_length};
                        cache_data[7*32 +: 32]  <= req_timestamp[31:0];
                        cache_data[8*32 +: 32]  <= req_timestamp[63:32];
                        cache_data[9*32 +: 32]  <= {16'b0, req_timestamp[79:64]};
                        cache_data[10*32 +: 32] <= req_timestamp[31:0];
                        cache_data[11*32 +: 32] <= req_timestamp[63:32];
                        cache_data[12*32 +: 32] <= {16'b0, req_timestamp[79:64]};

                        cache_dirty_mask <= 13'h1FFF;

                        flow_entry[31:0]    <= req_key[31:0];
                        flow_entry[63:32]   <= req_key[63:32];
                        flow_entry[95:64]   <= req_key[95:64];
                        flow_entry[127:96]  <= {24'b0, req_key[103:96]};
                        flow_entry[159:128] <= 32'd1;
                        flow_entry[191:160] <= {16'b0, req_length};
                        flow_entry[223:192] <= req_timestamp[31:0];
                        flow_entry[255:224] <= req_timestamp[63:32];
                        flow_entry[287:256] <= {16'b0, req_timestamp[79:64]};
                        flow_entry[319:288] <= req_timestamp[31:0];
                        flow_entry[351:320] <= req_timestamp[63:32];
                        flow_entry[383:352] <= {16'b0, req_timestamp[79:64]};

                        lookup_result <= RESULT_MISS;
                        lookup_done   <= 1'b1;
                        state         <= WAIT_VALID_LOW;

                    end else if (cache_key == req_key) begin
                        // HIT vindo da memoria: preserva first_timestamp.
                        cache_data[5*32 +: 32]  <= cache_data[5*32 +: 32] + 32'd1;
                        cache_data[6*32 +: 32]  <= cache_data[6*32 +: 32] + {16'b0, req_length};
                        cache_data[10*32 +: 32] <= req_timestamp[31:0];
                        cache_data[11*32 +: 32] <= req_timestamp[63:32];
                        cache_data[12*32 +: 32] <= {16'b0, req_timestamp[79:64]};

                        cache_dirty_mask <= cache_dirty_mask |
                                            13'h1C60;

                        flow_entry[31:0]    <= cache_data[1*32 +: 32];
                        flow_entry[63:32]   <= cache_data[2*32 +: 32];
                        flow_entry[95:64]   <= cache_data[3*32 +: 32];
                        flow_entry[127:96]  <= cache_data[4*32 +: 32];
                        flow_entry[159:128] <= cache_data[5*32 +: 32] + 32'd1;
                        flow_entry[191:160] <= cache_data[6*32 +: 32] + {16'b0, req_length};
                        flow_entry[223:192] <= cache_data[7*32 +: 32];
                        flow_entry[255:224] <= cache_data[8*32 +: 32];
                        flow_entry[287:256] <= cache_data[9*32 +: 32];
                        flow_entry[319:288] <= req_timestamp[31:0];
                        flow_entry[351:320] <= req_timestamp[63:32];
                        flow_entry[383:352] <= {16'b0, req_timestamp[79:64]};

                        lookup_result <= RESULT_HIT;
                        lookup_done   <= 1'b1;
                        state         <= WAIT_VALID_LOW;

                    end else begin
                        // Colisao: cache continua carregada, sem alteracao.
                        lookup_result <= RESULT_COLLISION;
                        if (collision_count != 32'hFFFFFFFF)
                            collision_count <= collision_count + 1'b1;
                        lookup_done <= 1'b1;
                        state       <= WAIT_VALID_LOW;
                    end
                end

                // ------------------------------------------------
                // WRITE-BACK: procura e grava somente palavras dirty.
                // ------------------------------------------------
                FLUSH_FIND: begin
                    if (cache_dirty_mask == 13'd0) begin
                        cache_valid <= 1'b0;

                        if (flush_for_scan) begin
                            scan_idx   <= 16'd0;
                            word_index <= 4'd0;
                            state      <= SCAN_V_REQ;
                        end else begin
                            word_index <= 4'd0;
                            state      <= FETCH_REQ;
                        end
                    end else if (cache_dirty_mask[flush_word]) begin
                        state <= FLUSH_REQ;
                    end else if (flush_word == 4'd12) begin
                        flush_word <= 4'd0;
                    end else begin
                        flush_word <= flush_word + 1'b1;
                    end
                end

                FLUSH_REQ: begin
                    state <= FLUSH_WAIT;
                end

                FLUSH_WAIT: begin
                    if (wr_done) begin
                        cache_dirty_mask[flush_word] <= 1'b0;

                        if (flush_word == 4'd12)
                            flush_word <= 4'd0;
                        else
                            flush_word <= flush_word + 1'b1;

                        state <= FLUSH_FIND;
                    end
                end

                // Impede nova captura enquanto hash_valid permanecer alto.
                WAIT_VALID_LOW: begin
                    if (!hash_valid)
                        state <= IDLE;
                end

                // ------------------------------------------------
                // Varredura da Flow Table apos descarregar a cache.
                // ------------------------------------------------
                SCAN_V_REQ: begin
                    state <= SCAN_V_WAIT;
                end

                SCAN_V_WAIT: begin
                    if (rd_valid) begin
                        if (rd_data[0]) begin
                            word_index <= 4'd1;
                            state      <= SCAN_R_REQ;
                        end else begin
                            state <= SCAN_NEXT;
                        end
                    end
                end

                SCAN_R_REQ: begin
                    state <= SCAN_R_WAIT;
                end

                SCAN_R_WAIT: begin
                    if (rd_valid) begin
                        flow_entry[(word_index-1)*32 +: 32] <= rd_data;

                        if (word_index == 4'd12) begin
                            state <= SCAN_SEND;
                        end else begin
                            word_index <= word_index + 1'b1;
                            state      <= SCAN_R_REQ;
                        end
                    end
                end

                SCAN_SEND: begin
                    if (fin_done)
                        state <= SCAN_ACK_LOW;
                end

                SCAN_ACK_LOW: begin
                    if (!fin_done) begin
                        if (INVALIDATE_AFTER_SEND)
                            state <= SCAN_INV_REQ;
                        else
                            state <= SCAN_NEXT;
                    end
                end

                SCAN_INV_REQ: begin
                    state <= SCAN_INV_WAIT;
                end

                SCAN_INV_WAIT: begin
                    if (wr_done)
                        state <= SCAN_NEXT;
                end

                SCAN_NEXT: begin
                    if (scan_idx == (SCAN_ENTRIES - 1)) begin
                        scan_done <= 1'b1;
                        state     <= IDLE;
                    end else begin
                        scan_idx   <= scan_idx + 1'b1;
                        word_index <= 4'd0;
                        state      <= SCAN_V_REQ;
                    end
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
