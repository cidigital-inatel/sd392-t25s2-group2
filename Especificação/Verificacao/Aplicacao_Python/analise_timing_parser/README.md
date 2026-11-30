# Packet Parser — Análise de timing (Vivado 2025.2)

## O que foi testado?

O objetivo foi verificar se o **Packet Parser corrigido** conseguiria funcionar com diferentes frequências de clock em uma FPGA. Para isso, o código SystemVerilog foi sintetizado, posicionado e roteado no Vivado, e os atrasos **internos entre registradores** foram analisados.

**Configuração:** FPGA `xc7z010iclg225-1L`, parâmetro `L3_OFFSET=14` e análise isolada (*out-of-context*, OOC). O modelo de FPGA foi adotado a partir de outro projeto do repositório; **é necessário confirmar se corresponde à placa final do TCC**.

## Como entender o resultado?

- **WNS (setup):** margem de tempo entre registradores. Se for **positivo ou zero**, atende ao período solicitado; se for **negativo**, não atende.
- **WHS (hold):** margem de hold. Valores positivos indicam que os caminhos internos analisados atendem à restrição.
- **PASS/FAIL:** aprovação ou falha das restrições de timing interno testadas. Não é resultado de simulação funcional.

## Resultados após roteamento

| Frequência | Período | WNS (setup) | WHS (hold) | Resultado |
|---|---:|---:|---:|---|
| 100 MHz | 10 ns | +0,997 ns | +0,118 ns | **PASS** |
| 125 MHz | 8 ns | +0,086 ns | +0,107 ns | **PASS** |
| 166,67 MHz | 6 ns | −1,466 ns | +0,119 ns | **FAIL** |
| 200 MHz | 5 ns | −2,483 ns | +0,142 ns | **FAIL** |
| 250 MHz | 4 ns | −3,345 ns | +0,129 ns | **FAIL** |

Os valores foram conferidos nos relatórios de timing do Vivado. O CSV consolidado está em [`resultados/resumo_timing.csv`](resultados/resumo_timing.csv).

## O que esses resultados mostram?

**100 MHz** passou na análise de timing interno e também foi a frequência usada nos testes funcionais e de estresse do Parser isolado com o PCAP oficial. Nos testes de estresse, os GAPs **40, 20, 10, 5, 2, 1 e 0** passaram na comparação pacote a pacote: 10.374 pacotes processados, 7.904 aceitos e 2.470 descartados corretamente, conforme a referência Python.

**125 MHz** também passou no timing interno, mas com margem pequena de apenas **0,086 ns**. **Isso não significa que o teste de estresse foi repetido a 125 MHz** — a aprovação aqui é apenas da análise de timing.

De **166,67 MHz em diante**, os períodos solicitados não foram atendidos, por violações de **setup**. As violações envolvem principalmente a lógica que calcula/localiza os deslocamentos dos bytes (`byte_offset` / `transport_offset`) e registra campos como os IPs e as portas TCP/UDP. O atraso de roteamento é parte relevante desses caminhos.

O limite máximo exato não foi determinado. **125 MHz é a maior frequência testada que passou**, e não uma Fmax física definitiva do projeto completo.

## Conclusão

Para os testes atuais, **100 MHz é uma frequência de referência mais conservadora**: foi validada na simulação RTL (inclusive GAP 0) e passou no timing interno pós-roteamento com margem maior. Os **125 MHz** são um resultado adicional positivo, porém com margem muito pequena e sem estresse funcional nessa frequência.

**Limitações:** a análise foi feita no Parser isolado, sem restrições de atraso para as **156 portas de entrada** e **201 portas de saída** indicadas pelo `check_timing`. Portanto, não prova o timing das interfaces nem garante operação na placa ou no sistema integrado. Também é preciso confirmar o modelo real da FPGA.

## Arquivos desta pasta

- `rodar_timing_parser.bat` e `timing_parser.tcl`: scripts usados para repetir a análise no Vivado.
- `README_TIMING.md`: instruções técnicas mais detalhadas de execução.
- `resultados/resumo_timing.csv`: resultados consolidados dos cinco períodos concluídos.
- `resultados/timing_summary_*.txt`: evidência dos relatórios pós-roteamento de cada frequência.
- `resultados/caminho_critico_*.txt`: início, fim e slack do caminho reg→reg mais crítico de cada frequência.

### Como reproduzir

No projeto local, a partir da pasta-raiz do ambiente de testes:

```powershell
.\analise_timing_parser\rodar_timing_parser.bat xc7z010iclg225-1L 14 "10,8,6,5,4"
```

**Atenção:** o `.bat` original lê o Parser corrigido de `simulacao_vivado\rtl_github\packet_parser.sv`, na pasta local dos testes. Essa fonte precisa existir e ser a **mesma versão corrigida** usada nesta análise. Essa estrutura local não vem automaticamente ao clonar o repositório. Antes de reproduzir no GitHub, ajuste o caminho do RTL, se necessário, e mantenha um vínculo claro com a versão do `packet_parser.sv` analisada.

Não é necessário versionar `parser_routed.dcp`, logs temporários de compilação ou toda a pasta `timing_parser_saida/`: são arquivos gerados, grandes ou reproduzíveis.
