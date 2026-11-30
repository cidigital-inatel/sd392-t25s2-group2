# Validação Ponta a Ponta — PCAP Completo (GAP 40)

**CI Digital — Inatel | T25S2 | Grupo 2**  
**Data da validação:** 30/11/2026  
**Status:** PASS — referência oficial atual da integração funcional.

## 1. Objetivo

Validar a cadeia completa de extração de características de fluxos TCP/IP utilizando o PCAP oficial do projeto, com o Packet Parser corrigido e espaçamento de 40 ciclos de clock entre quadros. Os resultados são comparados com uma referência independente em Python, tanto para os metadados de cada pacote quanto para os vetores finais de features.

Esta campanha substitui, como referência funcional atual, os testes anteriores limitados aos primeiros 10.000 registros.

## 2. Arquitetura integrada

```mermaid
flowchart LR
    P[PCAP / Testbench] --> PP[Packet Parser]
    PP --> FIU[FIU]
    FIU --> H[Hash Unit]
    H --> C[Controller]
    C <--> FT[(Flow Table)]
    C --> F[Flow Finalizer]
    F --> V[Feature Vector / CSV]
```

O módulo `top_extracao_features_com_parser.sv` integra diretamente o Packet Parser, o subsistema FIU/Hash, o Controller, a Flow Table e o Flow Finalizer.

A testbench alimenta o Parser com os quadros do PCAP, utilizando os sinais `TDATA`, `TKEEP`, `TVALID`, `TLAST`, `TUSER` e `timestamp_in`. Ao término da entrada, `pcap_done` dispara a varredura da Flow Table e a geração dos vetores finais.

## 3. Correção do Packet Parser

Durante a verificação independente, identificou-se que um pacote válido podia ser descartado após um pacote inválido devido à persistência de `drop_packet`.

A limpeza da flag no início de um novo quadro utilizava atribuição não bloqueante (`<=`), enquanto a verificação da flag no mesmo ciclo ainda podia observar o valor anterior.

Foram realizadas duas alterações pontuais no RTL:

```systemverilog
if ((state != IDLE) && drop_packet)
    state <= DROP_PROTO;
```

No encerramento do quadro (`TLAST`):

```systemverilog
state       <= IDLE;
byte_offset <= '0;
drop_packet <= 1'b0;
```

A interface e a finalização direta no `TLAST` foram preservadas.

### Regressão do caso identificado

| Pacote | Tipo | Esperado | Observado após correção |
|---|---|---|---|
| P00109 | IPv6 | Descartar | Descartado |
| P00110 | IPv4/TCP | Aceitar | Aceito |

Com a correção, os 191 pacotes válidos anteriormente descartados indevidamente na captura completa foram recuperados.

## 4. Configuração da simulação

| Parâmetro | Valor |
|---|---|
| Simulador | ModelSim |
| Arquivo de entrada | `teste.pcap` |
| Registros processados | 10.374 (captura completa) |
| Tipo de enlace | DLT_NULL (loopback) |
| `L3_OFFSET` | 4 bytes |
| Interface de entrada | 64 bits (até 8 bytes por ciclo) |
| Período de clock | 10 ns (100 MHz na simulação) |
| `GAP_CLOCKS` | 40 |
| `TUSER` | 1 nos quadros enviados pela testbench |
| Timestamp | 80 bits: 48 de segundos e 32 de nanossegundos |
| Entradas da Flow Table | 65.536 |
| Vetor final de features | 248 bits |
| Reset | Ativo em nível alto |

O GAP corresponde aos ciclos de espera inseridos pela testbench entre quadros, além dos ciclos necessários à transmissão de seus bytes. Não representa diretamente o intervalo entre pulsos de `hash_valid`.

## 5. Estratégia de verificação

### 5.1. Packet Parser

A testbench utiliza `expected_parser.mem`, contendo a referência para cada um dos 10.374 registros. Para cada pacote, verifica a emissão de `valid` e, quando aceito, a correspondência dos metadados:

- IP de origem e destino;
- Porta de origem e destino;
- Protocolo;
- Comprimento do pacote;
- Timestamp.

A referência considera IPv4 não fragmentado, IHL válido, TCP/UDP e disponibilidade dos quatro bytes das portas de transporte. O resultado individual é registrado em `parser_por_pacote_gap40.csv`.

### 5.2. Integração e agregação de fluxos

A `flow_key` possui 104 bits e é formada por `{src_ip, dst_ip, src_port, dst_port, protocol}`. A Hash Unit utiliza CRC16/CCITT-FALSE para gerar o índice de 16 bits.

O Controller classifica cada consulta em MISS (criação de fluxo), HIT (atualização do fluxo existente) ou COLLISION (descarte do pacote por colisão, preservando a entrada existente).

São verificadas as contagens de pacotes válidos, lookups concluídos, MISS, HIT, COLLISION e features geradas. Após o término da entrada, a Flow Table é varrida para disponibilizar os fluxos ao Finalizer.

### 5.3. Comparação das features

O script `comparar_features.py` compara o CSV produzido pelo RTL com `features_esperadas.csv`, utilizando a chave de fluxo e os valores de `packet_count`, `byte_count` e `duration`. Também detecta chaves duplicadas, features faltantes, extras ou divergentes.

## 6. Resultados obtidos

| Indicador | Referência Python | RTL — GAP 40 |
|---|---:|---:|
| Registros PCAP | 10.374 | 10.374 |
| Pacotes aceitos | 7.904 | 7.904 |
| Pacotes descartados pelo Parser | 2.470 | 2.470 |
| Lookups concluídos | 7.904 | 7.904 |
| MISS | 1.099 | 1.099 |
| HIT | 6.782 | 6.782 |
| COLLISION | 23 | 23 |
| Features finais | 1.099 | 1.099 |

A aplicação Python da frente de verificação também identificou 1.105 chaves de fluxo distintas nos pacotes aceitos. Esse indicador não foi contabilizado diretamente pela testbench. A quantidade de features é inferior ao número de chaves distintas devido à política de descarte de colisões.

As contagens são consistentes: 1.099 MISS + 6.782 HIT + 23 COLLISION = 7.904 lookups. Os 23 pacotes descartados por colisão são distintos dos 2.470 descartes realizados pelo Parser.

### 6.1. Evidência — Transcript do ModelSim

```text
REGRESSAO P  109: esperado=0 observado=0
REGRESSAO P  110: esperado=1 observado=1

RESULTADO FINAL - PCAP GRANDE - GAP 40
Registros enviados : 10374
Parser valid        : 7904
Lookups             : 7904
MISS                : 1099
HIT                 : 6782
COLLISION           : 23
Features geradas    : 1099
CSV                  : features_pcap_grande_completo_gap40.csv
PASS: PCAP completo; Parser por pacote e contagens integradas conferidos.
```

### 6.2. Evidência — Comparação RTL × Python

```text
Esperadas=1099 RTL=1099 faltantes=0 extras=0 divergentes=0
```

Todas as 1.099 features coincidiram com o arquivo de referência utilizado pelo script de comparação.

## 7. Comparação com GAP 80

| Indicador | GAP 80 | GAP 40 |
|---|---:|---:|
| Registros processados | 10.374 | 10.374 |
| Pacotes válidos | 7.904 | 7.904 |
| Lookups | 7.904 | 7.904 |
| Features conferidas | 1.099 | 1.099 |
| Features faltantes/extras/divergentes | 0/0/0 | 0/0/0 |
| Ciclos observados até `scan_done` | 228.481 | 228.481 |
| Tempo total simulado | 12.013.825 ns | 7.864.225 ns |
| Resultado | PASS | PASS |

A redução de 80 para 40 ciclos no espaçamento preservou integralmente os resultados funcionais e reduziu o tempo total simulado em aproximadamente 34,54%, incluindo a varredura final da tabela. Trata-se de tempo simulado, não de tempo de execução do simulador nem de desempenho medido em FPGA física.

## 8. Organização dos arquivos

| Arquivo | Descrição |
|---|---|
| `packet_parser.sv` | Parser com correção de `drop_packet` |
| `flow_identification_unit.sv` | Formação da chave de fluxo |
| `hash_unit.sv` | Cálculo do índice de hash |
| `fiu_hash_top.sv` | Integração FIU/Hash |
| `controller_base.sv` | Controle de consulta, atualização e varredura |
| `flow_table.sv` | Armazenamento dos registros de fluxo |
| `flow_finalizer.sv` | Geração do vetor final de features |
| `top_extracao_features_com_parser.sv` | Top unificado |
| `tb_pcap_grande_completo_gap40.sv` | Testbench da campanha oficial |
| `teste.pcap` | Captura original completa |
| `expected_parser.mem` | Referência individual do Parser |
| `features_esperadas.csv` | Vetores de referência Python |
| `comparar_features.py` | Comparador dos vetores finais |
| `run.do` | Script de compilação e execução no ModelSim |

Arquivos produzidos pela simulação:

- `parser_por_pacote_gap40.csv`: `packet_id`, `expected_valid`, `observed_valid`, `metadata_match`.
- `features_pcap_grande_completo_gap40.csv`: `feature_id`, `flow_key_hex`, `packet_count`, `byte_count`, `duration_hex`.

O vetor de 248 bits segue o layout:

| Bits | Campo | Largura |
|---|---|---:|
| `[247:144]` | `flow_key` | 104 |
| `[143:112]` | `packet_count` | 32 |
| `[111:80]` | `byte_count` | 32 |
| `[79:0]` | `duration` | 80 |

## 9. Reprodução do teste

Mantenha os arquivos da campanha na mesma pasta. No Transcript do ModelSim, navegue até essa pasta e execute:

```tcl
do run.do
```

O script compila os módulos SystemVerilog, carrega `tb_pcap_grande_completo_gap40` e executa `run -all`.

Após a conclusão da simulação, execute em um terminal, na mesma pasta:

```bash
python comparar_features.py
```

A aprovação exige o PASS da testbench e zero features faltantes, extras ou divergentes na comparação Python.

## 10. Limitações e próximos passos

- O resultado comprova a integração funcional para o PCAP utilizado e GAP 40; não estabelece o espaçamento mínimo universal da arquitetura.
- As interfaces sem `ready` e sem FIFO ainda limitam a capacidade de absorção de rajadas. A campanha anterior com GAP 20, antes da correção do Parser, apresentou perdas de transferências e deve ser repetida com a nova referência.
- A varredura final é disparada por `pcap_done`; o funcionamento contínuo durante a finalização de fluxos ainda necessita validação.
- Esta campanha foi executada no ModelSim, não constitui validação em Vivado ou em FPGA física.
- Recomenda-se preservar esta referência e comparar futuras otimizações de throughput com os mesmos 7.904 pacotes aceitos e 1.099 vetores esperados.

## 11. Conclusão

A campanha com o PCAP completo e GAP de 40 ciclos foi aprovada. A correção de `drop_packet` eliminou os descartes indevidos observados na captura, e todos os pacotes aceitos pelo Parser tiveram seus lookups concluídos no Controller. Os 1.099 vetores finais coincidiram integralmente com a referência Python utilizada na comparação.

Esta campanha é adotada como **baseline oficial atual da validação ponta a ponta**, para orientar as próximas etapas de integração e otimização de throughput.
