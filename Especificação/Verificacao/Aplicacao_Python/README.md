[README.md](https://github.com/user-attachments/files/35612809/README.md)
# Aplicacao de referencia em Python — Verificacao do TCC

**Arquivo de entrada oficial:** `entrada/teste.pcap` (captura original do GitHub). A aplicacao nao modifica esse arquivo nem o repositorio.

## 1. O que esta aplicacao faz

1. Le o `teste.pcap` com **Scapy** (usando `RawPcapReader`), mantendo a ordem dos registros e conferindo os bytes da captura contra um leitor binario de referencia que preserva os timestamps sem arredondamento.
2. Interpreta o formato **DLT_NULL/loopback** do PCAP oficial e prepara quadros **Ethernet II** com MACs sinteticos para o modo principal do Parser.
3. Aplica as regras de aceitacao do `packet_parser.sv`: IPv4, TCP/UDP, IHL valido, sem fragmentacao e com quatro bytes de portas L4 presentes. O modelo nao inventa validacao de checksum que o RTL atual nao realiza.
4. Calcula a **flow_key** de 104 bits: `{src_ip[31:0], dst_ip[31:0], src_port[15:0], dst_port[15:0], protocol[7:0]}`. Fluxos unidirecionais; o sentido inverso e outro fluxo.
5. Reproduz o CRC-16/CCITT-FALSE da `hash_unit.sv` e a politica do `controller_base.sv`/Flow Table: MISS cria, HIT atualiza e COLLISION descarta a chave conflitante mantendo a entrada anterior.
6. Calcula `packet_count`, `byte_count` (soma de **IPv4 Total Length**) e `duration` (80 bits: 48 segundos + 32 nanossegundos, com emprestimo ao atravessar um segundo).
7. Exporta os vetores de **248 bits**: `{flow_key[103:0], packet_count[31:0], byte_count[31:0], duration[79:0]}`.

## 2. Como executar no Windows

1. Instale o Python 3.10 ou superior.
2. Abra o Prompt de Comando na pasta da aplicacao.
3. Instale a biblioteca solicitada:

```bat
py -m pip install -r requirements.txt
```

4. Execute:

```bat
py modelo_referencia_pcap.py
```

Ou clique em `executar_windows.bat` depois de instalar as dependencias.

A Scapy e o leitor principal. Se ela nao puder ser instalada, existe um modo de contingencia **sem Scapy**, que le o mesmo PCAP binariamente:

```bat
py modelo_referencia_pcap.py --leitor nativo
```

Esse modo serve para verificar a reproducibilidade e nao substitui a execucao com Scapy solicitada pela atividade.

## 3. Arquivos gerados na pasta `saida/`

| Arquivo | Conteudo |
|---|---|
| `resumo.json` | Contagem de pacotes, descartes, chaves, MISS, HIT, COLLISION, vetores |
| `resultado_por_pacote.csv` | Um registro para cada pacote: P00001...P10374, TUSER, metadados, classificacao e descarte |
| `features_esperadas.csv` | Um registro por fluxo armazenado, contadores, timestamps, duracao, vetor hexadecimal |
| `feature_vectors_esperados.mem` | Um vetor esperado de 248 bits (62 hex) por linha, ordenado por indice de hash |
| `referencia_completa.json` | Dados completos e auditaveis de pacotes e features |
| `teste_ethernet_para_vivado.pcap` | **Arquivo derivado** com quadros Ethernet II para testes no modo principal do Parser |
| `SHA256_PCAP_ORIGINAL.txt` | Hash do `teste.pcap` original, para preservar rastreabilidade |

**Importante:** `teste_ethernet_para_vivado.pcap` nao e um segundo PCAP oficial; e um *artefato tecnico de adaptacao* gerado automaticamente a partir da unica fonte oficial `teste.pcap`.

## 4. Resultado da referencia Python no PCAP oficial

- **10.374 pacotes** na captura.
- **7.904 pacotes** aceitos pelas regras modeladas do Parser.
- **2.470 pacotes** descartados pelas regras modeladas do Parser.
- **1.105 chaves de fluxo distintas** nos pacotes aceitos.
- **1.099 MISS**, **6.782 HIT** e **23 pacotes descartados por colisao**.
- **1.099 vetores finais de features esperados**.

**Esses sao resultados da aplicacao Python, nao validacao ja realizada no Vivado.**

## 5. Comparacao com os vetores do HDL / XSim

O testbench precisa exportar os 248 bits de `feature_vector` sempre que `fin_done` indicar uma saida valida. O arquivo `monitor_features_tb.sv` e um modulo opcional que faz essa captura; instancie-o no seu testbench existente, ligando os quatro sinais, por exemplo:

```systemverilog
monitor_features_tb u_monitor (
  .clk(clk), .rst(rst), .fin_done(fin_done), .feature_vector(feature_vector)
);
```

Copie o arquivo `features_observadas_hdl.mem` gerado pela simulacao para a pasta da aplicacao. Depois execute:

```bat
py comparar_com_hdl.py --observado features_observadas_hdl.mem
```

A verificacao padrao respeita a ordem crescente de hash da varredura do Controller. Para ignorar a ordem (sem ignorar valores repetidos):

```bat
py comparar_com_hdl.py --observado features_observadas_hdl.mem --sem-ordem
```

**Nao use** `feature_vectors_esperados.mem` como se fosse `features_observadas_hdl.mem`: sao origens diferentes. Os 1.099 vetores *esperados* so serao comprovados no hardware quando a simulacao HDL produzir a saida correspondente.

## 6. Testes do programa Python

```bat
py -m unittest discover -s testes -v
```

Os testes cobrem CRC16 conhecido, colisao dirigida, normalizacao de loopback, rejeicao IPv6, subtracao ToD, e comparador de vetores.

## 7. Limites da campanha

- O PCAP original e do tipo `DLT_NULL` (loopback); a copia Ethernet II com MACs sinteticos adapta somente o encapsulamento. A unica referencia oficial continua sendo `teste.pcap`.
- O teste em software considera todos os pacotes aceitos entregues sequencialmente ao modelo. **O hardware atual nao possui FIFO/ready entre algumas etapas**, e a equipe ja executou testes com intervalo de 80 ciclos entre quadros. Volumes altos e processamento continuo exigem verificacao temporal separada.
- A contagem de pacotes de uma captura nao equivale ao numero de fluxos; pacotes de uma mesma 5-tupla sao agregados. Na colisao, a chave conflitante nao cria um novo vetor.
- `TUSER` nao e parte do PCAP. O padrao adotado e `TUSER=1`; o sinal pode ser alterado por arquivo `--tuser-json` em futuras campanhas, quando isso representar uma condicao criada pelo testbench.
- O checksum e outros criterios que o RTL atual nao implementa nao sao introduzidos artificialmente nesta referencia; eventuais melhorias futuras devem atualizar tanto o RTL quanto o modelo.
- O projeto RTL original **nao foi modificado**.

## 8. Origem das regras

Projeto: https://github.com/cidigital-inatel/sd392-t25s2-group2

Contratos consultados no GitHub:

- `Especificação/Extracao de Metadados/...` e `rtl/packet_parser/packet_parser.sv` — interpretacao do quadro;
- `Especificação/Extracao de Features/flow_identification_unit.sv` — composicao da chave;
- `Especificação/Extracao de Features/hash_unit.sv` — CRC16;
- `Especificação/Extracao de Features/controller_base.sv` — MISS/HIT/COLLISION;
- `Especificação/Extracao de Features/flow_finalizer.sv` — vetor e duracao;
- `Especificação/Verificacao/codigo_pcap_para_txt_comeco_mac.py` — conversao DLT_NULL/Ethernet.
