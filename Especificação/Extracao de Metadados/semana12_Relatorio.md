# Semana 12 | Integração e dimensionamento da FIFO

**TCC · Grupo 2 · Extração de features de tráfego TCP/IP em hardware**  
**Período:** 01 a 07/12/2026 · **Registro dos ensaios:** 07/12/2026

## 1. Escopo e resultado

A bancada recebeu vetores de metadados diretamente do testbench para avaliar a cadeia **FIU → Hash em pipeline → FIFO → Controller**. A FIU e a Hash em pipeline são da Alessandra; a integração usa o Controller da bancada do Samuel. A validação com o Parser final e com a versão mais recente do Controller da Elaine permanece uma etapa de integração.

**Resultado:** a execução corrigida no ModelSim reproduziu a referência do Icarus Verilog. Para a rajada de 181 entradas consecutivas, 176 posições foram suficientes para aceitar toda a rajada sem pausar a origem. Com 175 posições, as 181 entradas também foram concluídas, com 25 ciclos de espera na origem.

## 2. Diagnóstico da Flow Table

Na execução inicial, a Hash entregou 181 resultados e o Controller capturou todos. Porém, o Controller classificou todas as consultas como colisão e não gerou features. A primeira divergência entre simuladores apareceu na consulta ao índice de hash `0xB511`.

- A primeira leitura de `W0`, no endereço `0xB5110` (741.648), retornou `XXXXXXXX`. O bit de validade capturado ficou indefinido e a consulta foi classificada como colisão (`11`).
- O ModelSim mostrou a memória limitada a `[0:255]`. A opção `-gDEPTH=256`, usada para a FIFO, também afetava o parâmetro homônimo da Flow Table, cuja profundidade esperada é de 1.048.576 palavras.
- Ao retirar `-gDEPTH=256`, a FIFO manteve 256 posições pelo padrão do testbench. A leitura de `W0` passou a retornar `00000000`; o Controller reconheceu a entrada livre, registrou `MISS` (`01`) e avançou para a escrita.

## 3. Comparação entre simuladores

O CSV corrigido do ModelSim (`semana12_pipeline_depht_check.csv`) foi comparado com `pipeline_fifo_credit181.csv`, gerado no Icarus. Os **903 registros** coincidiram em todos os campos, na mesma ordem e nos mesmos ciclos.

| Evento | Registros idênticos |
|---|---:|
| SOURCE · entradas da bancada | 181 |
| HASH · resultados da Hash | 181 |
| CAPTURE · capturas pelo Controller | 181 |
| LOOKUP · consultas à Flow Table | 181 |
| FEATURE · features emitidas | 179 |

As consultas resultaram em **179 MISS, 1 HIT e 1 colisão**. A comparação verificou também o conteúdo das features; ela demonstra a reprodução do cenário RTL entre simuladores.

<!-- pagebreak -->

## 4. Dimensionamento da FIFO

Os ensaios no ModelSim mantiveram `MODE=2`, `N=181`, `GAP=1` e o vetor `reference181.mem`. Apenas a profundidade da FIFO foi alterada. O parâmetro exclusivo `TB_FIFO_DEPTH` foi repassado ao sistema de avaliação, sem alterar a profundidade da Flow Table.

| Métrica | 175 posições | 176 posições | 256 posições |
|---|---:|---:|---:|
| Entradas concluídas | 181 | 181 | 181 |
| Features geradas | 179 | 179 | 179 |
| Pico de ocupação | 175 | 176 | 176 |
| Pico de vagas reservadas | 175 | 176 | 176 |
| Espera da origem (ciclos) | 25 | 0 | 0 |
| Envio da origem (ciclos) | 206 | 181 | 181 |
| Conclusão (ciclos, campo completion_cycles) | 7.218 | 7.218 | 7.218 |
| Estouro / rejeição / fila restante | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |

**Critério de escolha:** 176 é a menor profundidade demonstrada para receber essa rajada sem espera: com 175 posições a fila chegou ao limite e a origem aguardou vagas. As duas profundidades preservaram as transferências e o tempo de conclusão. A capacidade adicional eliminou a espera na origem; o ritmo do Controller permaneceu o mesmo. O valor de 176 vale para esse estímulo e essa configuração.

## 5. Atendimento às orientações da Alessandra

| Orientação da Semana 12 | Evidência e situação |
|---|---|
| Integrar FIU, Hash em pipeline, FIFO e Controller | Validado em bancada com vetores na entrada da FIU. |
| Validar inserção, retirada, ordem, FIFO cheia e vazia e entradas consecutivas | Ordem confirmada pelo CSV. Ocupação máxima de 175 com espera na origem; com 176, entradas consecutivas. Fila vazia ao final. Uma captura dos sinais da FIFO pode documentar as transições. |
| Observar o gargalo do Controller e avaliar a FIFO antes dele | Na execução inicial sem FIFO, apenas 1 de 181 saídas da Hash foi capturada. Com FIFO e configuração corrigida, foram capturadas 181. Repetir o cenário sem FIFO com a Flow Table corrigida para comparar nas mesmas condições. |
| Avaliar rajadas e processamento contínuo | Rajada medida. Vazão sustentada ainda a medir. |
| Avançar no software de referência em Python | O comparativo registra a equivalência entre simuladores. O avanço do modelo de referência para os demais módulos ainda precisa ser registrado. |

<!-- pagebreak -->

## 6. Reprodução no ModelSim

Na raiz da bancada, com a biblioteca `work` preparada e sem uma simulação carregada, use a versão de `tb/tb_integrated.sv` com o parâmetro `TB_FIFO_DEPTH`. O bloco recompila o testbench e gera um CSV por profundidade.

```tcl
file mkdir resultados
vlog -sv -work work tb/tb_integrated.sv

foreach depth {175 176} {
    vsim -onfinish stop work.tb_integrated \
        -gMODE=2 -gTB_FIFO_DEPTH=$depth -gN=181 -gGAP=1 \
        +DATA=tb/vetores/reference181.mem \
        +LOG=resultados/semana12_fifo_${depth}.csv
    run -all
    quit -sim
}
```

O `run_modelsim.do` original ainda usa `-gDEPTH`. Antes de reutilizá-lo, ajuste os cenários integrados e com Parser para que a configuração da FIFO não sobrescreva o parâmetro da Flow Table. Para reproduzir a comparação sem FIFO, use `MODE=0` com os mesmos vetores, `N=181`, `GAP=1` e a Flow Table com sua profundidade padrão.

## 7. Evidências e continuidade

- **Bancada de origem:** pacote do Samuel, em `ensaios/Semana9_Validacao_Pipeline_FIFO`. CSV de referência em `analysis/events/pipeline_fifo_credit181.csv`.
- **Wave de diagnóstico:** captura de 07/12/2026, 23:28:07 no nome do arquivo. Mostra a primeira leitura de `B5110`, o retorno zero e a transição de `lookup_result` para `01`.
- **Transcript do cenário corrigido:** captura de 07/12/2026, 23:31:55 no nome do arquivo. Registra a execução com 256 posições e 179 features.
- **Transcript do dimensionamento:** captura de 07/12/2026, 23:51:51 no nome do arquivo. Registra os dois ensaios, com 25 e 0 ciclos de espera.
- **Próximas medições:** repetir a ligação direta com a Flow Table corrigida e medir a vazão com uma sequência prolongada de entradas. Quando o Parser final estiver disponível, validar as rajadas reais e a reação da origem à indicação de fila cheia.
