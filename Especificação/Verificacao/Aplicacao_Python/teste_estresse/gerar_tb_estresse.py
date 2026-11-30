#!/usr/bin/env python3
"""Gera um testbench de estresse, sem alterar o TB original do projeto.

Fonte: simulacao_vivado/tb_teste_pcap_oficial.sv
Saida: teste_estresse/tb_teste_pcap_estresse.sv

Diferencas fundamentais:
- zero gap VERDADEIRO: o primeiro beat do quadro seguinte pode vir no ciclo
  imediatamente posterior ao TLAST (sem TVALID=0 entre quadros);
- verificacao do Parser apos o TLAST, no mesmo ciclo, depois das NBAs (#1ns);
- opcional jitter deterministico e variacao do periodo de clock;
- resultados da simulacao sao escritos em arquivos separados.
"""
from __future__ import annotations
import argparse
from pathlib import Path
import re


def replace_once(s: str, old: str, new: str, what: str) -> str:
    n = s.count(old)
    if n != 1:
        raise ValueError(f"Fonte incompativel: esperado um trecho de {what}, encontrado {n}. Nenhum arquivo alterado.")
    return s.replace(old, new, 1)


def generate(source: str) -> str:
    s = source
    s = replace_once(s, "module tb_teste_pcap_oficial;", "module tb_teste_pcap_estresse;", "nome do modulo")
    s = replace_once(s, "integer gap_clocks = 120;", "integer gap_clocks = 0;\n    integer jitter_max = -1;\n    integer unsigned jitter_rng = 32'h13579BDF;", "gap padrao")

    # Saidas independentes: o testbench oficial e seus resultados ficam intocados.
    s = replace_once(s, 'string observed_mem_file = "features_observadas_hdl.mem";',
                     'string observed_mem_file = "stress_saida/features_observadas_estresse.mem";', "saida MEM")
    s = replace_once(s, 'string observed_csv_file = "saida/features_observadas_hdl.csv";',
                     'string observed_csv_file = "stress_saida/features_observadas_estresse.csv";', "saida CSV")

    old_clk = "    initial clk = 1'b0;\n    always #5 clk = ~clk;"
    new_clk = """    integer half_period_ns = 5;
    integer clock_arg_ok;
    initial begin
        clk = 1'b0;
        clock_arg_ok = $value$plusargs("HALF_PERIOD_NS=%d", half_period_ns);
        if (half_period_ns < 1)
            $fatal(1, "HALF_PERIOD_NS deve ser >=1");
        forever #(half_period_ns) clk = ~clk;
    end"""
    s = replace_once(s, old_clk, new_clk, "gerador de clock")

    # Controle refinado do fim de quadro: sem @negedge para inserir bubble em GAP=0.
    task_pat = re.compile(r"    // Transmite os bytes Ethernet II sintetizados em beats AXI-Stream de 8 bytes\.\n"
                          r"    task automatic send_ethernet_frame\b.*?^    endtask", re.MULTILINE | re.DOTALL)
    hits = list(task_pat.finditer(s))
    if len(hits) != 1:
        raise ValueError("Nao encontrei exatamente um task send_ethernet_frame do TB oficial. Nenhum arquivo alterado.")
    new_task = """    // ZERO-GAP REAL: nenhum beat ocioso entre dois TLAST/primeiro beat.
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
    endtask"""
    s = s[:hits[0].start()] + new_task + s[hits[0].end():]

    # O monitor original avaliava parser_valid no clock seguinte, usando total_records;
    # isso atribui a resposta ao pacote errado durante trafego back-to-back.
    # No estresse, o monitor so detecta o fim da varredura.
    monitor_pat = re.compile(r"    // Compara TODOS os metadados emitidos pelo Parser no pacote corrente\.\n"
                             r"    always @\(posedge clk\) begin.*?^    end\n\n"
                             r"    // Captura REAL", re.MULTILINE | re.DOTALL)
    matches = list(monitor_pat.finditer(s))
    if len(matches) != 1:
        raise ValueError("Monitor do Parser nao corresponde ao TB oficial. Nenhum arquivo alterado.")
    new_monitor = """    // Em back-to-back a verificacao do Parser ocorre dentro de send_ethernet_frame,
    // apos o TLAST e #1. Monitor independente apenas do fim do scan.
    always @(posedge clk) begin
        if (!reset && u_features.u_controller.scan_done)
            scan_done_seen = 1;
    end

    // Captura REAL"""
    s = s[:matches[0].start()] + new_monitor + s[matches[0].end():]

    s = replace_once(s, 'ok = $value$plusargs("GAP_CLOCKS=%d",gap_clocks);',
                     'ok = $value$plusargs("GAP_CLOCKS=%d",gap_clocks);\n'
                     '        ok = $value$plusargs("JITTER_MAX=%d",jitter_max);\n'
                     '        ok = $value$plusargs("JITTER_SEED=%d",jitter_rng);\n'
                     '        if (jitter_max < -1) $fatal(1,"JITTER_MAX deve ser >=-1");',
                     'leitura de plusargs')

    s = replace_once(s, '$fclose(file_pcap);\n        if (total_records!=expected_packet_count)',
                     '// Libera a entrada depois do ultimo TLAST, inclusive em GAP=0.\n'
                     "        @(negedge clk); TDATA='0; TKEEP='0; TVALID=0; TLAST=0; TUSER=0;\n"
                     '        $fclose(file_pcap);\n        if (total_records!=expected_packet_count)',
                     'desligamento ao final do PCAP')

    if not s.endswith('`default_nettype wire\n'):
        raise ValueError("Footer SystemVerilog inesperado")
    return s


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--source', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    args=p.parse_args()
    if not args.source.is_file():
        p.error('TB original nao encontrado: '+str(args.source))
    transformed = generate(args.source.read_text(encoding='utf-8-sig'))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(transformed, encoding='utf-8', newline='\n')
    print('Novo testbench criado:', args.output)
    print('TB original preservado:', args.source)
    print('Contem ZERO-GAP real, checagem no TLAST, jitter e clock configuravel.')

if __name__=='__main__':
    main()
