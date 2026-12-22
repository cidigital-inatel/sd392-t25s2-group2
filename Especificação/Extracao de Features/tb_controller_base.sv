`timescale 1ns/1ps

module tb_controller_cache;

    localparam logic [1:0] RESULT_MISS      = 2'b01;
    localparam logic [1:0] RESULT_HIT       = 2'b10;
    localparam logic [1:0] RESULT_COLLISION = 2'b11;

    localparam logic [103:0] KEY_A = 104'h123456789ABCDEF123456789AB;
    localparam logic [103:0] KEY_B = 104'h00000000000000000000000001;
    localparam logic [79:0] TS1 = 80'h0000000000000000001234;
    localparam logic [79:0] TS2 = 80'h0000000000000000005678;
    localparam logic [79:0] TS3 = 80'h0000000000000000009ABC;

    logic clk = 1'b0;
    logic rst = 1'b1;

    logic [15:0]  hash_index;
    logic [103:0] flow_key;
    logic [15:0]  packet_length;
    logic [79:0]  timestamp;
    logic         hash_valid;

    logic rd_en, rd_valid, wr_en, wr_done;
    logic [19:0] rd_addr, wr_addr;
    logic [31:0] rd_data, wr_data;

    logic [383:0] flow_entry;
    logic fin_valid;
    logic fin_done;
    logic pcap_done;

    integer errors = 0;
    integer reads = 0;
    integer writes = 0;

    // O Finalizer e mantido inativo neste testbench.
    assign fin_done = 1'b0;

    always #5 clk = ~clk;

    controller #(
        .SCAN_ENTRIES(4)
    ) dut (
        .clk(clk), .rst(rst),
        .hash_index(hash_index), .flow_key(flow_key),
        .packet_length(packet_length), .timestamp(timestamp),
        .hash_valid(hash_valid),
        .rd_en(rd_en), .rd_addr(rd_addr),
        .rd_data(rd_data), .rd_valid(rd_valid),
        .wr_en(wr_en), .wr_addr(wr_addr),
        .wr_data(wr_data), .wr_done(wr_done),
        .flow_entry(flow_entry), .fin_valid(fin_valid),
        .fin_done(fin_done), .pcap_done(pcap_done)
    );

    flow_table ft (
        .clk(clk), .rst(rst),
        .rd_en(rd_en), .rd_addr(rd_addr),
        .rd_data(rd_data), .rd_valid(rd_valid),
        .wr_en(wr_en), .wr_addr(wr_addr),
        .wr_data(wr_data), .wr_done(wr_done)
    );

    always @(posedge clk) begin
        if (!rst) begin
            if (rd_en) reads <= reads + 1;
            if (wr_en) writes <= writes + 1;
        end
    end

    task automatic send_packet(
        input logic [15:0] idx,
        input logic [103:0] key,
        input logic [15:0] len,
        input logic [79:0] ts
    );
        begin
            @(negedge clk);
            hash_index = idx;
            flow_key = key;
            packet_length = len;
            timestamp = ts;
            hash_valid = 1'b1;
            @(negedge clk);
            hash_valid = 1'b0;
        end
    endtask

    task automatic wait_done;
        integer timeout;
        begin
            timeout = 0;
            while (dut.lookup_done !== 1'b1 && timeout < 2000) begin
                @(negedge clk);
                timeout = timeout + 1;
            end
            if (timeout >= 2000)
                $fatal(1, "Timeout esperando lookup_done");
            @(negedge clk);
        end
    endtask

    task automatic check_cache_word(
        input integer word_no,
        input logic [31:0] expected,
        input string label
    );
        logic [31:0] actual;
        begin
            actual = dut.cache_data[word_no*32 +: 32];
            if (actual !== expected) begin
                $error("FALHA %s: esperado=%h obtido=%h", label, expected, actual);
                errors = errors + 1;
            end
        end
    endtask

    task automatic check_mem_word(
        input logic [19:0] addr,
        input logic [31:0] expected,
        input string label
    );
        begin
            if (ft.mem[addr] !== expected) begin
                $error("FALHA %s: endereco=%0d esperado=%h obtido=%h",
                       label, addr, expected, ft.mem[addr]);
                errors = errors + 1;
            end
        end
    endtask

    task automatic check_result(input logic [1:0] expected, input string label);
        begin
            if (dut.lookup_result !== expected) begin
                $error("FALHA %s: resultado esperado=%b obtido=%b",
                       label, expected, dut.lookup_result);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        hash_index = '0;
        flow_key = '0;
        packet_length = '0;
        timestamp = '0;
        hash_valid = 1'b0;
        pcap_done = 1'b0;

        repeat (4) @(negedge clk);
        rst = 1'b0;
        repeat (2) @(negedge clk);

        $display("TESTE 1: MISS carrega a nova entrada na cache");
        send_packet(16'd10, KEY_A, 16'd100, TS1);
        wait_done();
        check_result(RESULT_MISS, "MISS inicial");
        check_cache_word(0, 32'd1, "cache W0");
        check_cache_word(5, 32'd1, "cache packet_count");
        check_cache_word(6, 32'd100, "cache byte_count");
        if (dut.cache_dirty_mask !== 13'h1FFF) begin
            $error("FALHA: dirty mask do MISS deveria ser 1FFF");
            errors = errors + 1;
        end
        // A memória ainda nao foi atualizada: o registro esta dirty na cache.
        check_mem_word({16'd10,4'd0}, 32'd0, "memoria antes do write-back");

        $display("TESTE 2: HIT no mesmo fluxo atualiza somente a cache");
        send_packet(16'd10, KEY_A, 16'd50, TS2);
        wait_done();
        check_result(RESULT_HIT, "HIT em cache");
        check_cache_word(5, 32'd2, "cache packet_count apos HIT");
        check_cache_word(6, 32'd150, "cache byte_count apos HIT");
        check_cache_word(7, TS1[31:0], "first timestamp preservado");
        check_cache_word(10, TS2[31:0], "last timestamp atualizado");
        if (reads != 13 || writes != 0) begin
            $error("FALHA: esperado 13 leituras acumuladas e 0 escritas; reads=%0d writes=%0d",
                   reads, writes);
            errors = errors + 1;
        end

        $display("TESTE 3: colisao no mesmo indice e chave diferente");
        send_packet(16'd10, KEY_B, 16'd77, TS3);
        wait_done();
        check_result(RESULT_COLLISION, "COLLISION em cache");
        check_cache_word(5, 32'd2, "contador preservado apos colisao");
        if (dut.collision_count !== 32'd1) begin
            $error("FALHA: collision_count deveria ser 1");
            errors = errors + 1;
        end

        $display("TESTE 4: troca de indice descarrega a cache anterior");
        send_packet(16'd11, KEY_B, 16'd20, TS3);
        wait_done();
        check_result(RESULT_MISS, "MISS em novo indice");
        check_mem_word({16'd10,4'd0}, 32'd1, "write-back W0 fluxo 10");
        check_mem_word({16'd10,4'd5}, 32'd2, "write-back W5 fluxo 10");
        check_mem_word({16'd10,4'd6}, 32'd150, "write-back W6 fluxo 10");
        check_mem_word({16'd10,4'd7}, TS1[31:0], "write-back first timestamp");
        check_mem_word({16'd10,4'd10}, TS2[31:0], "write-back last timestamp");
        check_cache_word(5, 32'd1, "novo fluxo packet_count");

        $display("TESTE 5: segundo HIT no novo fluxo");
        send_packet(16'd11, KEY_B, 16'd5, 80'hABCDEF);
        wait_done();
        check_result(RESULT_HIT, "HIT no fluxo 11");
        check_cache_word(5, 32'd2, "fluxo 11 packet_count");
        check_cache_word(6, 32'd25, "fluxo 11 byte_count");

        if (errors == 0)
            $display("TODOS OS TESTES PASSARAM.");
        else
            $display("TESTES FINALIZADOS COM %0d ERRO(S).", errors);

        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "TIMEOUT global");
    end

endmodule
