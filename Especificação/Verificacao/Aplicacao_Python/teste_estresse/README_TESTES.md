[README_TESTES.md](https://github.com/user-attachments/files/35626076/README_TESTES.md)
# Testes de estresse de tráfego PCAP — Vivado/XSim

Este pacote **não altera** o GitHub nem os arquivos RTL; gera um **novo** testbench a partir do já validado `simulacao_vivado/tb_teste_pcap_oficial.sv`, existente em `APLICACAO_REFERENCIA_TESTE_PCAP`.

## Por que um testbench novo?

No testbench anterior, mesmo com `GAP_CLOCKS=0`, havia uma transição por `TVALID=0` entre quadros. Assim, um resultado `PASS` com GAP 0 **não teria demonstrado verdadeiro back-to-back**. Aqui, `TLAST` de um quadro pode ser seguido já no próximo ciclo pelo primeiro beat do quadro seguinte, sem bubble.

A verificação do `parser_valid` é feita logo após o `TLAST` e a atualização dos registradores, preservando a associação pacote → metadados mesmo quando não há ciclos ociosos. O teste continua comparando todos os vetores de features, na ordem, com a referência Python.

## Instalação

Extraia a pasta `teste_estresse` dentro de:

```
C:\Users\Dell\OneDrive\Documentos\aplicacao_python_tcc\APLICACAO_REFERENCIA_TESTE_PCAP\
```

A estrutura deve ficar assim:

```
APLICACAO_REFERENCIA_TESTE_PCAP\
  entrada\teste.pcap
  saida\parser_esperado.mem
  saida\feature_vectors_esperados.mem
  simulacao_vivado\tb_teste_pcap_oficial.sv
  simulacao_vivado\rtl_github\packet_parser.sv  (VERSAO CORRIGIDA)
  comparar_com_hdl.py
  teste_estresse\
    gerar_tb_estresse.py
    rodar_estresse_xsim.bat
    README_TESTES.md
```

Não execute `preparar_rtl_github.py` depois de aplicar sua correção local, porque poderá substituí-la. O script do pacote **não usa** esse preparador.

## Execução no PowerShell, com Vivado configurado

```powershell
cd "C:\Users\Dell\OneDrive\Documentos\aplicacao_python_tcc\APLICACAO_REFERENCIA_TESTE_PCAP"
.\teste_estresse\rodar_estresse_xsim.bat
```

O script compila **uma vez** e roda o PCAP oficial completo para os gaps 40, 20, 10, 5, 2, 1 e 0, todos com clock ideal de 10 ns. Para realizar uma segunda bateria funcional com período de 4 ns (250 MHz):

```powershell
.\teste_estresse\rodar_estresse_xsim.bat 2
```

**Atenção:** simulação RTL com clock ideal em 250 MHz **não** prova fechamento de timing nessa frequência; para isso, execute implementação place-and-route e relatórios STA no Vivado para o FPGA-alvo.

Os resultados ficam na pasta `stress_saida`:

- `resumo_gap.csv`: aprovação de cada gap;
- `log_gap*_half*.txt`: logs por execução;
- `features_gap*_half*.mem` e `.csv`: saídas observadas do HDL;
- `compile.log` e `elab.log`: diagnóstico do Vivado.

## Critérios de aprovação

A campanha de cada gap só é aprovada se:

1. Todas as verificações **por pacote** do Parser passarem, inclusive metadados;
2. A varredura terminar, com **7.904 pacotes aceitos** e **1.099 features**;
3. O HDL gerar **1.099 vetores idênticos**, na ordem, ao modelo Python;
4. O processo XSim encerrar com sucesso.

Uma falha de GAP 0 pode ser **esperada** por limitação arquitetural: o Controller, na versão atual, aceita `hash_valid` somente em `IDLE`, e não existe `ready`/FIFO para segurar pacotes durante uma consulta. Nesse caso, o resultado é valioso: indica que a arquitetura precisa de buffer, `ready`/`valid` ou controle de fluxo para suportar taxas contínuas.

## Interpretação de frequência e velocidade

- **GAP** é o número de ciclos completamente ociosos entre quadros. GAP 0 significa back-to-back.
- Uma simulação RTL ideal pode indicar **em quais espaçamentos** a arquitetura funciona, mas não garante funcionamento em qualquer frequência.
- A velocidade máxima em hardware depende do período de clock, restrições de timing, FPGA-alvo, temporização de memória, I/O e `setup/hold` após implementação.
- Para medir throughput real, registre a distribuição de tamanhos de quadro e os ciclos de entrada e saída; não derive Gbit/s diretamente de um GAP em ciclos sem considerar a ocupação do barramento.

**Referências:** arquivos de integração de `Integração/pcap_teste_3` no repositório do projeto e `simulacao_vivado/tb_teste_pcap_oficial.sv` da aplicação Python.
