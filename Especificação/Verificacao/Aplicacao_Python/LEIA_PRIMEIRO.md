[LEIA_PRIMEIRO.md](https://github.com/user-attachments/files/35614252/LEIA_PRIMEIRO.md)
# Verificacao no Vivado/XSim com o PCAP oficial `teste.pcap`

Este pacote amplia a **aplicacao de referencia Python que voce ja executou**. O unico PCAP usado como fonte de entrada e `entrada/teste.pcap`. A conversao do encapsulamento DLT_NULL para Ethernet II ocorre **em memoria, no testbench**, sem criar ou substituir outro PCAP oficial.

## 1. Onde colocar os arquivos

Extraia este ZIP e copie a pasta **`simulacao_vivado`** para dentro da pasta `APLICACAO_REFERENCIA_TESTE_PCAP` ja existente:

```text
APLICACAO_REFERENCIA_TESTE_PCAP/
  modelo_referencia_pcap.py
  comparar_com_hdl.py
  entrada/
    teste.pcap                         <- PCAP OFICIAL (ja existente)
  saida/
    resultado_por_pacote.csv           <- Python (ja existente)
    feature_vectors_esperados.mem      <- Python (ja existente)
    resumo.json                        <- Python (ja existente)
    parser_esperado.mem                <- criado pelo passo 2
    features_observadas_hdl.csv        <- criado APENAS pelo XSim
  simulacao_vivado/                    <- COPIAR A PASTA DESTE ZIP
    tb_teste_pcap_oficial.sv
    gerar_parser_esperado.py
    preparar_rtl_github.py
    rodar_xsim.bat
    rtl_github/                        <- criado pelo passo 3
  features_observadas_hdl.mem           <- criado APENAS pelo XSim
```

## 2. Gerar a referencia por pacote (PowerShell)

Entre na pasta `APLICACAO_REFERENCIA_TESTE_PCAP` e execute:

```powershell
py modelo_referencia_pcap.py
py simulacao_vivado\gerar_parser_esperado.py
```

O segundo comando gera `saida/parser_esperado.mem` a partir de `resultado_por_pacote.csv` e verifica se os resultados foram produzidos a partir do PCAP oficial intacto. Cada linha corresponde ao mesmo pacote P00001, P00002, ..., P10374.

**Formato de cada linha (201 bits / 51 digitos hex):** `valid(1) || src_ip(32) || dst_ip(32) || src_port(16) || dst_port(16) || protocol(8) || packet_length(16) || timestamp_ToD(80)`.

## 3. Obter os RTL existentes no GitHub

Com acesso a internet no Windows:

```powershell
py simulacao_vivado\preparar_rtl_github.py
```

O script baixa os fontes da **branch main** do repositório da equipe em `simulacao_vivado/rtl_github/`. **Nao faz commits nem modifica o GitHub.**

O Top original pode gerar o erro de compilacao XSim observado na campanha inicial. Para contornar isso, o script cria **somente uma copia local** `top_extracao_features_entrada_xsim_compat.sv`, trocando as declaracoes `input logic` por `input wire logic` (sem alteracao intencional na logica funcional). O script de simulacao usa essa copia e nao compila o Top original simultaneamente.

**A verificacao ainda deve ser repetida com o Top oficial corrigido pela equipe.**

## 4. Rodar no Vivado 2025.2 / XSim

**No Vivado Tcl Shell** (ou no PowerShell em que `xvlog`, `xelab` e `xsim` estejam no PATH), estando na pasta da aplicacao:

```powershell
.\simulacao_vivado\rodar_xsim.bat
```

O `.bat` chama `xvlog`, `xelab` e `xsim`, usando os arquivos do RTL local e o testbench preparado. A documentacao oficial da AMD descreve este fluxo em tres etapas.

O teste e **funcional com intervalo de 120 clocks** entre quadros para nao confundir problemas de throughput com a verificacao das features. Se necessario, abra o .bat e ajuste o argumento `GAP_CLOCKS=120`. Isso NAO valida trafego continuo sem fila/ready.

A Flow Table tem 65.536 slots CRC16 (1.048.576 palavras de 32 bits); ao final, o Controller varre TODOS os 65.536 indices. A campanha integral pode consumir muitos recursos do simulador.

Se preferir abrir o projeto graficamente, adicione as oito fontes de RTL baixadas (usando APENAS a copia `_xsim_compat.sv` em vez do Top original), adicione `tb_teste_pcap_oficial.sv` como simulation source, selecione `tb_teste_pcap_oficial` como Simulation Top e configure o diretório de trabalho e os arquivos de entrada conforme caminhos do testbench. Para reproduzir de forma consistente, o .bat e a opcao mais simples.

## 5. Resultados e comparacao com o Python

O XSim deve criar (somente se a simulacao chegar ate a captura dos vetores):

- `features_observadas_hdl.mem`: **saidas REAIS de `feature_vector`**, uma linha por pulso de `fin_done`;
- `saida/features_observadas_hdl.csv`: os mesmos vetores divididos por campo.

No PowerShell:

```powershell
py comparar_com_hdl.py --observado features_observadas_hdl.mem
```

O comparador verifica os vetores contra `saida/feature_vectors_esperados.mem` (calculado exclusivamente pelo Python). **Nao copie o esperado para o observado.**

Na execucao do testbench, ele proprio compara duas coisas:

1. Os metadados recebidos pelo Parser, pacote a pacote, com a referencia Python, destacando `P00001` etc. em caso de erro;
2. Os vetores finais [247:0], em ordem de hash crescente, com o MEM do modelo Python.

### Contagens de referencia — NAO sao resultados do XSim

| Medida | Calculada pelo Python |
| --- | ---: |
| Pacotes no PCAP oficial | 10.374 |
| Metadados aceitos pelo Parser | 7.904 |
| Pacotes descartados pelo Parser | 2.470 |
| Chaves de fluxo distintas | 1.105 |
| MISS | 1.099 |
| HIT | 6.782 |
| Pacotes descartados por colisao de hash | 23 |
| Features esperadas apos politica de colisao | 1.099 |

Os 23 descartes por colisao estao **dentro** dos 7.904 pacotes inicialmente aceitos pelo Parser. Nao sao os mesmos 2.470 descartes do Parser.

## 6. Se aparecer FAIL

- `FileNotFoundError` no comparador: o XSim ainda nao produziu `features_observadas_hdl.mem`, ou o comando esta em outra pasta.
- `Nao foi possivel abrir PCAP` no XSim: confira o diretorio de trabalho; deve ser a pasta que contem `entrada/` e `saida/`.
- `Pxxxxx` com metadados divergentes: investigar a transmissao AXI/TKEEP/timestamp e o Parser.
- `PROTOCOL_VIOLATION` / contagem de features menor: a arquitetura nao possui FIFO nem ready entre todos os estagios. Ajustar o espacamento e/ou corrigir controle de fluxo no RTL oficial; nao declarar PASS artificialmente.
- `scan_done=0`: investigar timeout e protocolo de finalizacao (sinal `pcap_done`).
- MEM observado menor que 1.099: mesmo que a aplicacao Python execute corretamente, ainda nao corresponde a uma validacao positiva no hardware.

## 7. O que foi reaproveitado

- Interface do `packet_parser.sv` do projeto; entrada `TDATA[63:0]`, `TKEEP[7:0]`, `TVALID`, `TLAST`, `TUSER`, `timestamp_in`.
- `flow_identification_unit.sv`: `flow_key` = src_ip || dst_ip || src_port || dst_port || protocol.
- `hash_unit.sv`: CRC-16/CCITT-FALSE.
- `controller_base.sv`, `flow_table.sv`, `flow_finalizer.sv`: MISS, HIT, COLLISION, contador de pacotes, bytes (IPv4 Total Length), duracao ToD.
- Testbench anterior `tb_pcap_to_features_semana8.sv`: base para streaming por 64 bits e varredura no final; adaptado agora para leitura DLT_NULL, referencias dinamicas e muitos pacotes.
- Aplicacao Python ja entregue: `modelo_referencia_pcap.py` e `comparar_com_hdl.py`.

Nenhum RTL do GitHub foi alterado ou enviado de volta ao repositorio. **Esta entrega inclui o testbench e scripts, nao um resultado PASS de Vivado que nao foi executado neste ambiente.**
