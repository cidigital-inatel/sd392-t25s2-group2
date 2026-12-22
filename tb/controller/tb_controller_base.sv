`timescale 1ns/1ps

// Testbench abrangente para controller.sv com cache de uma entrada.
// Executar junto com controller.sv. O modelo de Flow Table esta incluido.
// SCAN_ENTRIES=13 permite varrer os indices 0..12 usados nos testes.

module tb_controller_cache;
    localparam logic [1:0] RESULT_MISS      = 2'b01;
    localparam logic [1:0] RESULT_HIT       = 2'b10;
    localparam logic [1:0] RESULT_COLLISION = 2'b11;

    localparam logic [103:0] KEY_A = 104'h123456789ABCDEF123456789AB;
    localparam logic [103:0] KEY_B = 104'h00000000000000000000000001;
    localparam logic [103:0] KEY_C = 104'h0FEDCBA9876543210FEDCBA987;

    logic clk = 1'b0;
    logic rst = 1'b1;
    logic [15:0] hash_index;
    logic [103:0] flow_key;
    logic [15:0] packet_length;
    logic [79:0] timestamp;
    logic hash_valid;
    logic rd_en, rd_valid, wr_en, wr_done;
    logic [19:0] rd_addr, wr_addr;
    logic [31:0] rd_data, wr_data;
    logic [383:0] flow_entry;
    logic fin_valid, fin_done, pcap_done;

    integer errors = 0;
    integer reads = 0;
    integer writes = 0;
    integer fin_count = 0;
    integer fin_wait_cycles = 0;
    logic [383:0] last_fin_entry;

    always #5 clk = ~clk;

    controller #(.SCAN_ENTRIES(13), .INVALIDATE_AFTER_SEND(1'b1)) dut (
        .clk(clk), .rst(rst),
        .hash_index(hash_index), .flow_key(flow_key),
        .packet_length(packet_length), .timestamp(timestamp),
        .hash_valid(hash_valid),
        .rd_en(rd_en), .rd_addr(rd_addr), .rd_data(rd_data), .rd_valid(rd_valid),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data), .wr_done(wr_done),
        .flow_entry(flow_entry), .fin_valid(fin_valid), .fin_done(fin_done),
        .pcap_done(pcap_done)
    );

    // Flow Table comportamental: leitura e escrita sincrona, latencia de 1 ciclo.
    logic [31:0] mem [0:((1<<20)-1)];
    integer k;
    initial begin
        for (k = 0; k < (1<<20); k = k + 1) mem[k] = 32'd0;
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            rd_data <= 32'd0;
            rd_valid <= 1'b0;
            wr_done <= 1'b0;
        end else begin
            rd_valid <= rd_en;
            wr_done <= wr_en;
            if (rd_en) rd_data <= mem[rd_addr];
            if (wr_en) mem[wr_addr] <= wr_data;
        end
    end

    // Finalizer simplificado: registra cada entrada e devolve fin_done.
    always_ff @(posedge clk) begin
        if (rst) begin
            fin_done <= 1'b0;
            fin_wait_cycles <= 0;
            fin_count <= 0;
            last_fin_entry <= '0;
        end else begin
            fin_done <= 1'b0;
            if (fin_valid) begin
                if (fin_wait_cycles == 2) begin
                    last_fin_entry <= flow_entry;
                    fin_count <= fin_count + 1;
                    fin_done <= 1'b1;
                    fin_wait_cycles <= 0;
                end else begin
                    fin_wait_cycles <= fin_wait_cycles + 1;
                end
            end else begin
                fin_wait_cycles <= 0;
            end
        end
    end

    always @(posedge clk) begin
        if (!rst) begin
            if (rd_en) reads <= reads + 1;
            if (wr_en) writes <= writes + 1;
        end
    end

    task automatic fail(input string msg);
        begin $error("FALHA: %s", msg); errors = errors + 1; end
    endtask

    task automatic send_packet(
        input logic [15:0] idx,
        input logic [103:0] key,
        input logic [15:0] len,
        input logic [79:0] ts
    );
        begin
            @(negedge clk);
            hash_index = idx; flow_key = key; packet_length = len;
            timestamp = ts; hash_valid = 1'b1;
            @(negedge clk);
            hash_valid = 1'b0;
        end
    endtask

    task automatic wait_lookup;
        integer timeout;
        begin
            timeout = 0;
            while (dut.lookup_done !== 1'b1 && timeout < 3000) begin
                @(negedge clk); timeout = timeout + 1;
            end
            if (timeout >= 3000) $fatal(1, "Timeout esperando lookup_done");
            @(negedge clk);
        end
    endtask

    task automatic wait_scan;
        integer timeout;
        begin
            timeout = 0;
            while (dut.scan_done !== 1'b1 && timeout < 10000) begin
                @(negedge clk); timeout = timeout + 1;
            end
            if (timeout >= 10000) $fatal(1, "Timeout esperando scan_done");
            @(negedge clk);
        end
    endtask

    task automatic check_result(input logic [1:0] exp, input string label);
        if (dut.lookup_result !== exp)
            fail($sformatf("%s: resultado esperado %b, obtido %b", label, exp, dut.lookup_result));
    endtask

    task automatic check_cache(input integer word_no, input logic [31:0] exp, input string label);
        if (dut.cache_data[word_no*32 +: 32] !== exp)
            fail($sformatf("%s: esperado %h, obtido %h", label, exp,
                           dut.cache_data[word_no*32 +: 32]));
    endtask

    task automatic check_mem(input logic [19:0] addr, input logic [31:0] exp, input string label);
        if (mem[addr] !== exp)
            fail($sformatf("%s: endereco %0d esperado %h, obtido %h", label, addr, exp, mem[addr]));
    endtask

    task automatic reset_dut;
        begin
            @(negedge clk); rst = 1'b1; hash_valid = 1'b0; pcap_done = 1'b0;
            repeat (3) @(negedge clk);
            rst = 1'b0;
            repeat (2) @(negedge clk);
        end
    endtask

    integer wr_before;
    integer fin_before;
    initial begin
        hash_index = '0; flow_key = '0; packet_length = '0;
        timestamp = '0; hash_valid = 1'b0; pcap_done = 1'b0;
        repeat (4) @(negedge clk); rst = 1'b0;
        repeat (2) @(negedge clk);

        $display("TESTE 1 - MISS inicial e inicializacao dos campos");
        send_packet(16'd10, KEY_A, 16'd100, 80'h00000000000000001234);
        wait_lookup(); check_result(RESULT_MISS, "MISS inicial");
        check_cache(0, 1, "valid"); check_cache(5, 1, "packet_count");
        check_cache(6, 100, "byte_count");
        check_cache(7, 32'h1234, "first timestamp low");
        if (dut.cache_dirty_mask !== 13'h1FFF) fail("MISS deveria marcar W0..W12 como dirty");
        check_mem({16'd10,4'd0}, 0, "memoria nao deve receber escrita antes do write-back");

        $display("TESTE 2 - HIT repetido atualiza cache sem acesso a memoria");
        send_packet(10, KEY_A, 50, 80'h00000000000000005678); wait_lookup();
        check_result(RESULT_HIT, "HIT 1");
        send_packet(10, KEY_A, 25, 80'h00000000000000009ABC); wait_lookup();
        check_result(RESULT_HIT, "HIT 2");
        check_cache(5, 3, "packet_count apos varios HITs");
        check_cache(6, 175, "byte_count apos varios HITs");
        check_cache(7, 32'h1234, "first timestamp preservado");
        check_cache(10, 32'h9ABC, "last timestamp atualizado");
        if (reads != 13 || writes != 0) fail("HIT em cache realizou acesso inesperado a Flow Table");

        $display("TESTE 3 - colisao na mesma linha nao altera a cache");
        send_packet(10, KEY_B, 77, 80'h1111); wait_lookup();
        check_result(RESULT_COLLISION, "colisao em cache");
        check_cache(5, 3, "packet_count preservado apos colisao");
        check_cache(6, 175, "byte_count preservado apos colisao");
        if (dut.collision_count != 1) fail("collision_count deveria ser 1");

        $display("TESTE 4 - troca de indice descarrega todas as palavras dirty do MISS");
        wr_before = writes;
        send_packet(11, KEY_B, 20, 80'h2222); wait_lookup();
        check_result(RESULT_MISS, "MISS indice 11");
        if ((writes - wr_before) != 13) fail("write-back inicial deveria gravar 13 palavras");
        check_mem({16'd10,4'd0}, 1, "W0 fluxo 10");
        check_mem({16'd10,4'd5}, 3, "W5 fluxo 10");
        check_mem({16'd10,4'd6}, 175, "W6 fluxo 10");
        check_mem({16'd10,4'd7}, 32'h1234, "W7 fluxo 10");
        check_mem({16'd10,4'd10}, 32'h9ABC, "W10 fluxo 10");

        $display("TESTE 5 - dirty mask seletiva apos HIT em fluxo carregado da memoria");
        // O fluxo 11 foi criado no TESTE 4 e ainda esta dirty.
        // Usa um indice temporario para forcar seu write-back; depois volta
        // ao indice 11 para carregar a entrada existente da memoria.
        // O indice 65535 fica fora do intervalo da varredura (0..12).
        send_packet(16'd65535, KEY_C, 16'd1, 80'h2223);
        wait_lookup(); check_result(RESULT_MISS, "MISS temporario 65535");
        send_packet(11, KEY_B, 5, 80'h3333);
        wait_lookup(); check_result(RESULT_HIT, "HIT fluxo 11 carregado da memoria");

        // Agora a cache do fluxo 11 tem somente W5, W6, W10, W11 e W12 dirty.
        wr_before = writes;
        send_packet(12, KEY_C, 9, 80'h4444); wait_lookup(); check_result(RESULT_MISS, "MISS fluxo 12");
        if ((writes - wr_before) != 5)
            fail($sformatf("apos HIT, write-back deveria gravar 5 palavras, gravou %0d", writes-wr_before));
        check_mem({16'd11,4'd5}, 2, "W5 atualizado fluxo 11");
        check_mem({16'd11,4'd6}, 25, "W6 atualizado fluxo 11");
        check_mem({16'd11,4'd10}, 32'h3333, "W10 atualizado fluxo 11");

        $display("TESTE 6 - colisao apos cache dirty preserva os dados antes do flush");
        send_packet(12, KEY_B, 99, 80'h5555); wait_lookup(); check_result(RESULT_COLLISION, "colisao fluxo 12");
        check_cache(5, 1, "contador fluxo 12 preservado");
        check_cache(6, 9, "bytes fluxo 12 preservados");

        $display("TESTE 7 - pcap_done descarrega cache dirty antes da varredura");
        fin_before = fin_count;
        @(negedge clk); pcap_done = 1'b1;
        @(negedge clk); pcap_done = 1'b0;
        wait_scan();
        // Apos a varredura, W0 deve estar zerado porque o fluxo foi
        // enviado ao Finalizer e invalidado. W5 confirma o write-back.
        check_mem({16'd12,4'd0}, 0, "W0 fluxo 12 invalidado apos finalizacao");
        check_mem({16'd12,4'd5}, 1, "W5 fluxo 12 preservado apos write-back");
        if (fin_count - fin_before != 3)
            fail($sformatf("esperava 3 entradas finalizadas (10,11,12), recebeu %0d", fin_count-fin_before));
        check_mem({16'd10,4'd0}, 0, "fluxo 10 invalidado");
        check_mem({16'd11,4'd0}, 0, "fluxo 11 invalidado");
        check_mem({16'd12,4'd0}, 0, "fluxo 12 invalidado");

        $display("TESTE 8 - segunda varredura nao deve reenviar entradas invalidadas");
        fin_before = fin_count;
        @(negedge clk); pcap_done = 1'b1;
        @(negedge clk); pcap_done = 1'b0;
        wait_scan();
        if (fin_count != fin_before) fail("segunda varredura reenviou fluxo ja invalidado");

        $display("TESTE 9 - MISS sobre entrada previamente existente com chave igual (HIT da memoria)");
        // Prepara uma entrada valida diretamente no modelo de memoria.
        mem[{16'd2,4'd0}] = 1;
        mem[{16'd2,4'd1}] = KEY_A[31:0];
        mem[{16'd2,4'd2}] = KEY_A[63:32];
        mem[{16'd2,4'd3}] = KEY_A[95:64];
        mem[{16'd2,4'd4}] = {24'd0,KEY_A[103:96]};
        mem[{16'd2,4'd5}] = 7;
        mem[{16'd2,4'd6}] = 700;
        mem[{16'd2,4'd7}] = 32'hAAAA;
        mem[{16'd2,4'd8}] = 0;
        mem[{16'd2,4'd9}] = 0;
        mem[{16'd2,4'd10}] = 32'hBBBB;
        mem[{16'd2,4'd11}] = 0;
        mem[{16'd2,4'd12}] = 0;
        send_packet(2, KEY_A, 30, 80'hCCCC); wait_lookup(); check_result(RESULT_HIT, "HIT vindo da memoria");
        check_cache(5, 8, "contador existente incrementado");
        check_cache(6, 730, "bytes existentes incrementados");
        check_cache(7, 32'hAAAA, "first timestamp original preservado");
        check_cache(10, 32'hCCCC, "last timestamp atualizado");

        $display("TESTE 10 - colisao identificada apos FETCH da memoria");
        send_packet(2, KEY_C, 10, 80'hDDDD); wait_lookup();
        check_result(RESULT_COLLISION, "colisao apos FETCH");
        check_cache(5, 8, "contador preservado apos colisao pos-FETCH");

        $display("TESTE 11 - contadores de 32 bits seguem aritmetica modulo 2^32");
        // Forca os campos da cache para valores proximos do overflow.
        dut.cache_data[5*32 +: 32] = 32'hFFFFFFFF;
        dut.cache_data[6*32 +: 32] = 32'hFFFFFFF0;
        dut.cache_dirty_mask = 13'h1FFF;
        send_packet(2, KEY_A, 16'd32, 80'hEEEE); wait_lookup();
        check_result(RESULT_HIT, "HIT overflow");
        check_cache(5, 0, "packet_count overflow");
        check_cache(6, 16, "byte_count overflow");

        $display("TESTE 12 - reset limpa estado e invalida cache (dados dirty nao sao persistidos)");
        reset_dut();
        if (dut.cache_valid !== 1'b0) fail("cache_valid deveria ser zero apos reset");
        if (dut.cache_dirty_mask !== 13'd0) fail("dirty_mask deveria ser zero apos reset");
        if (dut.state !== dut.IDLE) fail("FSM deveria retornar a IDLE apos reset");

        $display("TESTE 13 - pacote novo apos reset volta a ser MISS");
        send_packet(3, KEY_C, 44, 80'h123456); wait_lookup();
        check_result(RESULT_MISS, "MISS apos reset");
        check_cache(5, 1, "packet_count apos reset");

        if (errors == 0) $display("\nTODOS OS TESTES PASSARAM (%0d cenarios).", 13);
        else $display("\nTESTES FINALIZADOS COM %0d ERRO(S).", errors);
        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "TIMEOUT GLOBAL DO TESTBENCH");
    end
endmodule
