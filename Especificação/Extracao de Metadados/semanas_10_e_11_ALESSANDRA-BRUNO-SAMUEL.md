# Semanas 10 e 11 — Avaliação da FIFO e do pipeline FIU–Hash

Projeto SD392 · Inatel · Grupo 2  
Este material reúne a avaliação da FIFO e do pipeline FIU–Hash para as Semanas 10 e 11. Os ensaios da Semana 9, quando o grupo conversou com o professor Felipe, servem de referência para esta avaliação.

## Resumo para a reunião

A FIFO antes da Hash sequencial absorveu rajadas e evitou perdas quando a origem respeitou `in_ready`. Na versão em pipeline, a FIU e a Hash aceitaram uma transação por ciclo no ModelSim. O relatório do Samuel mostra que, na integração completa, o Controller ainda limita a vazão e que uma FIFO após a Hash, com reserva de vagas, desacopla os blocos. O ensaio no ModelSim reproduziu a entrega das transações ao Controller, mas divergiu na classificação e na extração de features.

## Atendimento às orientações da Alessandra

1. **Interface:** na versão sequencial, a FIFO fica entre a FIU e a Hash. A escrita ocorre quando a FIU sinaliza dado válido e a FIFO sinaliza espaço; a leitura ocorre quando a FIFO sinaliza dado válido e a Hash sinaliza prontidão. `fifo_full` e `fifo_empty` indicam os extremos de ocupação.
2. **Largura:** 200 bits antes da Hash: chave de fluxo (104), comprimento (16) e timestamp (80). Na alternativa após a Hash, são 216 bits, incluindo o índice de 16 bits.
3. **Profundidade:** a cada ciclo, subtraia as retiradas acumuladas das chegadas acumuladas. O maior saldo indica a profundidade para o perfil avaliado. Na bancada sequencial, a Hash aceitou uma nova transferência a cada 16 ciclos em regime ocupado, enquanto a rajada solicitava uma a cada 3. Como exemplo de estimativa, se 32 entradas chegarem e a Hash retirar seis até a última chegada, restarão 26 posições ocupadas nesse instante. A profundidade exata depende da primeira retirada, da latência da FIU e das transferências simultâneas. Sem definir o perfil de tráfego de referência, não há profundidade final.
4. **Rajadas e fila cheia:** a fila de 8 posições foi exercitada até lotar. A origem aguardou prontidão; essa política evita perdas somente quando a origem pode esperar.

## Resultados da FIFO antes da Hash sequencial

| Estímulo | Ocupação máxima | Espera na origem |
|---|---:|---:|
| 8 entradas; intervalo solicitado de 3 ciclos | 6 | 0 |
| 32 entradas; intervalo solicitado de 3 ciclos | 8 | 263 ciclos |
| 32 entradas; intervalo solicitado de 16 ciclos | 1 | 0 |

Também passou o ensaio de reset síncrono ativo em nível alto durante a ocupação. O escopo desse ensaio é FIU, FIFO e Hash; ele não valida o efeito de reset na Flow Table.

## FIU e Hash em pipeline

No ModelSim, o pacote da Alessandra passou com 181 vetores funcionais, intervalo de iniciação de um ciclo e latência integrada de 16 ciclos na convenção da bancada. A suíte de robustez contabilizou 243 transações aceitas: 214 entregues e 29 canceladas deliberadamente por reset. Veja o Transcript e a Wave em `evidencias`. Os arquivos originais fornecidos pela Alessandra estão em `ensaios/fiu_hash_pipeline_alessandra`.

## Integração com o Controller

| Cenário | Icarus (relatório do Samuel) | ModelSim 2020.1 (Transcript) |
|---|---|---|
| Pipeline direto ao Controller, 181 entradas | 1 concluída | Pendente |
| Pipeline com FIFO de 256 posições e créditos, 181 entradas | 181 concluídas, 179 features | 181 concluídas, 181 colisões, zero features |
| Sequencial com duas FIFOs de 8 posições, 181 entradas | 181 concluídas, 179 features | 181 concluídas, 181 colisões, zero features |
| Parser com 8 quadros, nas duas arquiteturas com FIFO | 8 concluídos, 4 features em cada configuração | 8 concluídos, 8 colisões, zero features em cada configuração |

A referência para os cenários corretos de 181 entradas é 179 MISS, 1 HIT e 1 COLLISION. A simulação do ModelSim encerrou sem erros do simulador, mas não reproduziu a classificação. Para investigar, observar a primeira consulta à Flow Table com a tabela vazia: endereço, palavra retornada, bit de validade e ciclo de amostragem pelo Controller. Na referência, a primeira entrada deve produzir MISS. Não foi aplicada correção funcional ao RTL.

A FIFO após a Hash é uma proposta sustentada pela campanha no Icarus. O controle de créditos reserva espaço para saídas que ainda estão em trânsito no pipeline. A varredura deve começar somente após a drenagem. O Packet Parser atual não dispõe de prontidão para pausar; a política de admissão e a recuperação da Flow Table após reset seguem como decisões de integração. As profundidades ensaiadas são específicas dos estímulos usados.

## Arquivos e reprodução

- `ensaios/semana9_fifo_fiu_hash_BRUNO_SAMUEL`: RTL, testbench e roteiro da FIFO antes da Hash.
- `ensaios/fiu_hash_pipeline_alessandra`: fontes, vetores e documentação originais do pipeline.
- `ensaios/Semana9_Validacao_Pipeline_FIFO`: pacote do Samuel com os estímulos e as fontes auxiliares já preparados; inclui a campanha do Icarus, os roteiros e seus dados de referência.
- `referencias`: relatório da FIFO da Semana 9 e análise técnica do Samuel, com os nomes originais.
- `evidencias`: capturas do ModelSim. As capturas do Controller registram a divergência, não uma aprovação.

Para repetir a integração, feche o projeto manual e, no Transcript do ModelSim, use `cd {caminho/até/ensaios/Semana9_Validacao_Pipeline_FIFO}` com o caminho real da pasta que contém `analysis` e `sources`. Em seguida, execute `do analysis/run_modelsim_semanas10_11.do`. Os vetores preparados permitem iniciar sem instalar o Python. Os CSVs gerados pelo roteiro atualizado ficam em `analysis/events`, com prefixo `model1011_`. O roteiro usa um modelsim.ini local e não precisa de edição de caminhos internos. Sua execução no ModelSim ainda precisa ser confirmada.

Para o GitHub, publique esta pasta em uma branch de revisão. Preserve a identificação Semana 9 nas referências históricas e deixe fora bibliotecas compiladas, configurações locais e arquivos temporários do simulador.
