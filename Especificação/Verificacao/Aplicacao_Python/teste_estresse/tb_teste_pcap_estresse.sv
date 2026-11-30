`timescale 1ns/1ps
`default_nettype none

// VERIFICACAO - CAMPANHA COM O UNICO PCAP OFICIAL: entrada/teste.pcap
// - Le PCAP classic, little-endian, microssegundos, DLT_NULL=0.
// - DLT_NULL -> Ethernet II em memoria (nao altera o PCAP original).
// - Compara TODOS os metadados do Parser com saida/parser_esperado.mem.
// - Compara TODOS os vetores [247:0] com saida/feature_vectors_esperados.mem.
// - Salva a saida REAL do HDL em features_observadas_hdl.mem e CSV.
// - Campanha FUNCIONAL com intervalo entre quadros, NAO mede throughput.
// - RTL do projeto nao e modificado por este testbench.
//
// IMPORTANTE: executar a partir da raiz APLICACAO_REFERENCIA_TESTE_PCAP,
// onde existem entrada/ e saida/.
module tb_teste_pcap_estresse;
    localparam integer MAX_RAW_BYTES = 8192;
    localparam integer MAX_FRAMES = 20000;
    localparam integer MAX_FEATURES = 65536;
    localparam integer SCAN_ENTRIES_TB = 65536; // Todos os indices CRC16 [0..65535]
    localparam integer SCAN_TIMEOUT = 3000000;

    string pcap_file = "entrada/teste.pcap";
    string parser_expected_file = "saida/parser_esperado.mem";
    string features_expected_file = "saida/feature_vectors_esperados.mem";
    string observed_mem_file = "stress_saida/features_observadas_estresse.mem";
    string observed_csv_file = "stress_saida/features_observadas_estresse.csv";
    integer gap_clocks = 0;
    integer jitter_max = -1;
    integer unsigned jitter_rng = 32'h13579BDF;
    integer verbose_packets = 0;

    logic clk, reset;
    logic [63:0] TDATA;
    logic [7:0] TKEEP;
    logic TVALID, TLAST, TUSER;
    logic [79:0] timestamp_in;

    logic [31:0] src_ip, dst_ip;
    logic [15:0] src_port, dst_port, packet_length;
    logic [7:0] protocol;
    logic [79:0] parser_timestamp;
    logic parser_valid;
    logic pcap_done;
    logic [247:0] feature_vector;
    logic fin_done;

    logic [7:0] raw_bytes [0:MAX_RAW_BYTES-1];
    logic [7:0] eth_bytes [0:MAX_RAW_BYTES+9];
    logic [7:0] global_header [0:23];

    // Parser: 1 bit valid + 200 bits de {IPs,portas,proto,length,timestamp}
    logic [200:0] parser_expected [0:MAX_FRAMES-1];
    logic [247:0] features_expected [0:MAX_FEATURES-1];

    integer expected_packet_count, expected_valid_count, expected_feature_count;
    integer total_records, parser_received, features_received;
    integer errors, scan_done_seen;
    integer file_pcap, file_mem, file_csv;
    integer i, ok, nread, frame_len, raw_len, old_parser_count;
    integer family_le, family_be, family, eth_type;
    integer packet_index, lane, at, this_beat, scan_ticks;
    integer ch;
    logic [7:0] temp_byte;
    logic [200:0] temp_parser;
    logic [247:0] temp_feature;
    logic [199:0] actual_metadata;
    longint unsigned ts_sec, ts_frac, incl_len, orig_len;
    logic [31:0] nanoseconds;
    logic [79:0] tod_value;

    packet_parser #(.TS_WIDTH(80), .L3_OFFSET(14)) u_parser (
        .clk(clk), .reset(reset),
        .TDATA(TDATA), .TKEEP(TKEEP), .TVALID(TVALID),
        .TLAST(TLAST), .TUSER(TUSER), .timestamp_in(timestamp_in),
        .src_ip(src_ip), .dst_ip(dst_ip), .src_port(src_port),
        .dst_port(dst_port), .protocol(protocol),
        .packet_length(packet_length), .timestamp(parser_timestamp),
        .valid(parser_valid)
    );

    top_extracao_features_com_entrada #(
        .INVALIDATE_AFTER_SEND(1'b1),
        .SCAN_ENTRIES(SCAN_ENTRIES_TB)
    ) u_features (
        .clk(clk), .rst(reset),
        .src_ip_in(src_ip), .dst_ip_in(dst_ip),
        .src_port_in(src_port), .dst_port_in(dst_port),
        .protocol_in(protocol), .packet_length_in(packet_length),
        .timestamp_in(parser_timestamp), .in_valid(parser_valid),
        .pcap_done(pcap_done),
        .feature_vector(feature_vector), .fin_done(fin_done)
    );

    integer half_period_ns = 5;
    integer clock_arg_ok;
    initial begin
        clk = 1'b0;
        clock_arg_ok = $value$plusargs("HALF_PERIOD_NS=%d", half_period_ns);
        if (half_period_ns < 1)
            $fatal(1, "HALF_PERIOD_NS deve ser >=1");
        forever #(half_period_ns) clk = ~clk;
    end

    task automatic read_byte(input integer fd, output logic [7:0] value, output integer valid_byte);
        integer c;
        begin
            c = $fgetc(fd);
            if (c < 0) begin value = 8'h00; valid_byte = 0; end
            else begin value = c[7:0]; valid_byte = 1; end
        end
    endtask

    task automatic read_u32_le(input integer fd, output longint unsigned value, output integer count);
        logic [7:0] b0, b1, b2, b3;
        integer v0, v1, v2, v3;
        begin
            read_byte(fd,b0,v0);
            read_byte(fd,b1,v1);
            read_byte(fd,b2,v2);
            read_byte(fd,b3,v3);
            count = v0 + v1 + v2 + v3;
            value = longint'(b0) | (longint'(b1)<<8) |
                    (longint'(b2)<<16) | (longint'(b3)<<24);
        end
    endtask

    // ZERO-GAP REAL: nenhum beat ocioso entre dois TLAST/primeiro beat.
    // O Parser e checado no proprio TLAST apos atualizacao por NBA.
    task automatic send_ethernet_frame(input integer bytes, input logic [79:0] packet_tod);
        integer base, k, n, effective_gap;
        logic [199:0] observed_parser_metadata;
        begin
            base = 0;
            while (base < bytes) begin
                n = bytes-base;
                if (n > 8) n = 8;
                @(negedge clk);
                TDATA = '0;
                TKEEP = '0;
                TVALID = 1'b1;
                TLAST = ((base+n) == bytes);
                TUSER = 1'b1;
                timestamp_in = packet_tod;
                for (k = 0; k < n; k = k+1) begin
                    TDATA[k*8 +: 8] = eth_bytes[base+k];
                    TKEEP[k] = 1'b1;
                end
                @(posedge clk);
                #1;  // aguarda valid e metadados do Parser serem registrados
                base = base+n;
            end

            if (parser_valid !== parser_expected[total_records-1][200]) begin
                errors = errors+1;
                if (errors < 30)
                    $display("ERRO P%05d: Parser valid esperado=%b observado=%b (gap=%0d)",
                             total_records, parser_expected[total_records-1][200],
                             parser_valid, gap_clocks);
            end
            if (parser_valid === 1'b1) begin
                parser_received = parser_received+1;
                observed_parser_metadata = {src_ip,dst_ip,src_port,dst_port,
                                            protocol,packet_length,parser_timestamp};
                if (observed_parser_metadata !== parser_expected[total_records-1][199:0]) begin
                    errors = errors+1;
                    if (errors < 30)
                        $display("ERRO P%05d: metadata esperada=%050h observada=%050h",
                                 total_records, parser_expected[total_records-1][199:0],
                                 observed_parser_metadata);
                end
            end

            // Gap fixo, ou jitter deterministico em [0, JITTER_MAX].
            if (jitter_max >= 0) begin
                jitter_rng = (jitter_rng * 32'd1664525) + 32'd1013904223;
                effective_gap = int'(jitter_rng % (jitter_max+1));
            end else effective_gap = gap_clocks;

            if (effective_gap > 0) begin
                @(negedge clk);
                TDATA='0; TKEEP='0; TVALID=0; TLAST=0; TUSER=0;
                repeat (effective_gap) @(posedge clk);
                #1;
            end
            // Se effective_gap = 0, nao reduz TVALID no final do pacote.
            // O prox. send_frame muda TDATA no negedge seguinte: nenhum bubble.
        end
    endtask

    // Em back-to-back a verificacao do Parser ocorre dentro de send_ethernet_frame,
    // apos o TLAST e #1. Monitor independente apenas do fim do scan.
    always @(posedge clk) begin
        if (!reset && u_features.u_controller.scan_done)
            scan_done_seen = 1;
    end

    // Captura REAL da saida do Finalizer no meio ciclo oposto ao update sequencial.
    always @(negedge clk) begin
        if (!reset && fin_done) begin
            if (file_mem != 0) $fdisplay(file_mem,"%062h",feature_vector);
            if (file_csv != 0)
                $fdisplay(file_csv,"%0d,%026h,%0d,%0d,%0d,%0d,%062h",
                          features_received+1,feature_vector[247:144],
                          feature_vector[143:112],feature_vector[111:80],
                          feature_vector[79:32],feature_vector[31:0],feature_vector);
            if (features_received >= expected_feature_count) begin
                errors = errors+1;
                if (errors < 20) $display("ERRO: vetor excedente #%0d",features_received+1);
            end else if (feature_vector !== features_expected[features_received]) begin
                errors = errors+1;
                if (errors < 20)
                    $display("ERRO vetor #%0d: esperado=%062h observado=%062h",
                             features_received+1,features_expected[features_received],feature_vector);
            end
            features_received = features_received+1;
            if ((features_received % 100) == 0)
                $display("[SIM] Vetores capturados: %0d/%0d",features_received,expected_feature_count);
        end
    end

    initial begin
        reset=1'b1;
        TDATA='0; TKEEP='0; TVALID=0; TLAST=0; TUSER=0;
        timestamp_in='0; pcap_done=0;
        expected_packet_count=0; expected_valid_count=0; expected_feature_count=0;
        total_records=0; parser_received=0; features_received=0;
        errors=0; scan_done_seen=0; scan_ticks=0;
        file_mem=0; file_csv=0; file_pcap=0;

        // Sobrescrita de caminhos e gap por parametros +ARGUMENTO=valor.
        ok = $value$plusargs("PCAP_FILE=%s",pcap_file);
        ok = $value$plusargs("PARSER_EXPECTED=%s",parser_expected_file);
        ok = $value$plusargs("FEATURES_EXPECTED=%s",features_expected_file);
        ok = $value$plusargs("OBSERVED_MEM=%s",observed_mem_file);
        ok = $value$plusargs("OBSERVED_CSV=%s",observed_csv_file);
        ok = $value$plusargs("GAP_CLOCKS=%d",gap_clocks);
        ok = $value$plusargs("JITTER_MAX=%d",jitter_max);
        ok = $value$plusargs("JITTER_SEED=%d",jitter_rng);
        if (jitter_max < -1) $fatal(1,"JITTER_MAX deve ser >=-1");
        ok = $value$plusargs("VERBOSE=%d",verbose_packets);
        if (gap_clocks < 0) $fatal(1,"GAP_CLOCKS deve ser >=0");

        // Le vetores por fscanf para nao exigir numero fixo de fluxos.
        file_pcap=$fopen(features_expected_file,"r");
        if (file_pcap==0) $fatal(1,"Sem referencia Python: %s",features_expected_file);
        while (!$feof(file_pcap)) begin
            nread=$fscanf(file_pcap,"%h",temp_feature);
            if (nread==1) begin
                if (expected_feature_count==MAX_FEATURES) $fatal(1,"MAX_FEATURES insuficiente");
                features_expected[expected_feature_count]=temp_feature;
                expected_feature_count=expected_feature_count+1;
            end else if (nread==0) $fatal(1,"Linha invalida em %s",features_expected_file);
        end
        $fclose(file_pcap);
        if (expected_feature_count==0) $fatal(1,"Nenhum vetor no arquivo esperado");

        // Le uma expectativa para cada registro P00001, P00002, ...
        file_pcap=$fopen(parser_expected_file,"r");
        if (file_pcap==0) $fatal(1,"Execute gerar_parser_esperado.py primeiro: %s",parser_expected_file);
        while (!$feof(file_pcap)) begin
            nread=$fscanf(file_pcap,"%h",temp_parser);
            if (nread==1) begin
                if (expected_packet_count==MAX_FRAMES) $fatal(1,"MAX_FRAMES insuficiente");
                parser_expected[expected_packet_count]=temp_parser;
                if (temp_parser[200]) expected_valid_count=expected_valid_count+1;
                expected_packet_count=expected_packet_count+1;
            end else if (nread==0) $fatal(1,"Linha invalida em %s",parser_expected_file);
        end
        $fclose(file_pcap);
        if (expected_packet_count==0) $fatal(1,"Nenhuma referencia de pacote");

        file_mem=$fopen(observed_mem_file,"w");
        if (file_mem==0) $fatal(1,"Nao foi possivel criar: %s",observed_mem_file);
        file_csv=$fopen(observed_csv_file,"w");
        if (file_csv==0) $fatal(1,"Nao foi possivel criar: %s",observed_csv_file);
        $fdisplay(file_csv,"numero,flow_key_hex,packet_count,byte_count,duration_seconds,duration_nanoseconds,feature_vector_hex");

        repeat (5) @(posedge clk);
        @(negedge clk); reset=1'b0;

        // Abre o arquivo oficial, e nao o PCAP convertido.
        file_pcap=$fopen(pcap_file,"rb");
        if (file_pcap==0) $fatal(1,"Nao foi possivel abrir PCAP oficial: %s",pcap_file);
        for (i=0;i<24;i=i+1) begin
            read_byte(file_pcap,global_header[i],ok);
            if (ok!=1) $fatal(1,"Cabecalho global PCAP incompleto");
        end
        if (global_header[0]!==8'hd4 || global_header[1]!==8'hc3 ||
            global_header[2]!==8'hb2 || global_header[3]!==8'ha1)
            $fatal(1,"Este TB espera PCAP classico little-endian em microssegundos (arquivo oficial)");
        if (global_header[4]!==8'h02 || global_header[6]!==8'h04)
            $fatal(1,"Versao PCAP diferente da esperada: 2.4");
        if (global_header[20]!==8'h00 || global_header[21]!==8'h00 ||
            global_header[22]!==8'h00 || global_header[23]!==8'h00)
            $fatal(1,"Este TB espera o PCAP oficial DLT_NULL=0 (nao um PCAP Ethernet convertido)");

        $display("[SIM] PCAP oficial: %s",pcap_file);
        $display("[SIM] Pacotes esperados: %0d; aceitos: %0d; vetores: %0d; gap: %0d",
                 expected_packet_count,expected_valid_count,expected_feature_count,gap_clocks);
        while (1) begin
            read_u32_le(file_pcap,ts_sec,nread);
            if (nread==0) break;
            if (nread!=4) $fatal(1,"Registro PCAP incompleto: timestamp segundos");
            read_u32_le(file_pcap,ts_frac,nread);
            if (nread!=4) $fatal(1,"Registro PCAP incompleto: timestamp microssegundos");
            read_u32_le(file_pcap,incl_len,nread);
            if (nread!=4) $fatal(1,"Registro PCAP incompleto: incl_len");
            read_u32_le(file_pcap,orig_len,nread);
            if (nread!=4) $fatal(1,"Registro PCAP incompleto: orig_len");
            if (ts_frac>=1000000) $fatal(1,"Timestamp PCAP invalido no registro %0d",total_records+1);
            if (incl_len>MAX_RAW_BYTES || incl_len>orig_len)
                $fatal(1,"Registro %0d excede buffer ou orig_len: %0d",total_records+1,incl_len);
            raw_len=int'(incl_len);
            for (i=0;i<raw_len;i=i+1) begin
                read_byte(file_pcap,raw_bytes[i],ok);
                if (!ok) $fatal(1,"Payload PCAP truncado no registro %0d",total_records+1);
            end
            if (total_records>=expected_packet_count)
                $fatal(1,"PCAP possui mais registros que o modelo Python");
            total_records=total_records+1;

            // PCAP oficial DLT_NULL: 4 bytes de familia + pacote IP.
            // MACs locais sinteticos iguais aos do modelo Python.
            eth_bytes[0]=8'h02; eth_bytes[1]=0; eth_bytes[2]=0;
            eth_bytes[3]=0; eth_bytes[4]=0; eth_bytes[5]=8'h02;
            eth_bytes[6]=8'h02; eth_bytes[7]=0; eth_bytes[8]=0;
            eth_bytes[9]=0; eth_bytes[10]=0; eth_bytes[11]=8'h01;

            family_le=0; family_be=0;
            if (raw_len>=4) begin
                family_le = int'(raw_bytes[0]) | (int'(raw_bytes[1])<<8) |
                            (int'(raw_bytes[2])<<16) | (int'(raw_bytes[3])<<24);
                family_be = (int'(raw_bytes[0])<<24) | (int'(raw_bytes[1])<<16) |
                            (int'(raw_bytes[2])<<8) | int'(raw_bytes[3]);
            end
            family=0;
            if (family_le==2 || family_le==24 || family_le==28 || family_le==30)
                family=family_le;
            else if (family_be==2 || family_be==24 || family_be==28 || family_be==30)
                family=family_be;
            eth_type=0;
            if (family==2) eth_type=16'h0800;
            if (family==24 || family==28 || family==30) eth_type=16'h86dd;
            eth_bytes[12]=(eth_type>>8)&255;
            eth_bytes[13]=eth_type&255;
            frame_len=14;
            for (i=4;i<raw_len;i=i+1) begin
                eth_bytes[frame_len]=raw_bytes[i];
                frame_len=frame_len+1;
            end
            if (frame_len>MAX_RAW_BYTES+10) $fatal(1,"Quadro Ethernet excede buffer");

            nanoseconds=32'(ts_frac*1000);
            tod_value={ts_sec[47:0],nanoseconds};
            old_parser_count=parser_received;
            send_ethernet_frame(frame_len,tod_value);
            if (parser_expected[total_records-1][200]) begin
                if (parser_received!=old_parser_count+1) begin
                    errors=errors+1;
                    if (errors<20)
                        $display("ERRO P%05d: esperado 1 metadado do Parser, foram %0d",
                                 total_records,parser_received-old_parser_count);
                end
            end else if (parser_received!=old_parser_count) begin
                errors=errors+1;
                if (errors<20) $display("ERRO P%05d: esperado DROP, houve parser_valid",total_records);
            end
            if (verbose_packets || (total_records%1000)==0)
                $display("[SIM] P%05d/%0d; aceitos Parser=%0d; erros=%0d",
                         total_records,expected_packet_count,parser_received,errors);
        end
        // Libera a entrada depois do ultimo TLAST, inclusive em GAP=0.
        @(negedge clk); TDATA='0; TKEEP='0; TVALID=0; TLAST=0; TUSER=0;
        $fclose(file_pcap);
        if (total_records!=expected_packet_count) begin
            errors=errors+1;
            $display("ERRO: PCAP=%0d pacotes, referencia=%0d",total_records,expected_packet_count);
        end
        if (parser_received!=expected_valid_count) begin
            errors=errors+1;
            $display("ERRO: Parser=%0d aceitos, referencia=%0d",parser_received,expected_valid_count);
        end

        // Ao terminar a amostra, o Controller percorre TODOS os indices CRC16.
        repeat (20) @(posedge clk);
        @(negedge clk); pcap_done=1'b1;
        @(negedge clk); pcap_done=1'b0;
        while (!scan_done_seen && scan_ticks<SCAN_TIMEOUT) begin
            @(posedge clk);
            scan_ticks=scan_ticks+1;
        end
        repeat (4) @(posedge clk);
        @(negedge clk);
        $fclose(file_mem);
        $fclose(file_csv);
        $display("\n========== RESULTADO CAMPANHA PCAP OFICIAL ==========");
        $display("PCAP recebido:              %0d",total_records);
        $display("Parser esperado/observado: %0d / %0d",expected_valid_count,parser_received);
        $display("Features esperado/observ.: %0d / %0d",expected_feature_count,features_received);
        $display("Divergencias:                %0d",errors);
        $display("Scan concluido:              %0d",scan_done_seen);
        $display("MEM observada:               %s",observed_mem_file);
        $display("====================================================\n");
        if (scan_done_seen && (expected_feature_count==features_received) && (errors==0)) begin
            $display("PASS: teste.pcap oficial verificado contra referencias Python");
            $finish;
        end else $fatal(1,"FAIL: divergencia ou varredura incompleta - inspecionar logs e P#####");
    end
endmodule
`default_nettype wire
