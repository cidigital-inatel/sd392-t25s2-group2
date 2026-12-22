# Controller — Implementação de cache de uma entrada

Este documento apresenta as modificações realizadas no Controller para implementar uma cache interna de uma entrada da Flow Table, com o objetivo de reduzir os acessos à memória durante o processamento de pacotes pertencentes ao mesmo fluxo.

A nova implementação utiliza uma estratégia de *write-back*, com controle das palavras modificadas por meio de uma máscara dirty.

## 1. Modificações implementadas

Foi adicionada uma cache interna capaz de armazenar uma entrada da Flow Table, composta por 13 palavras de 32 bits (416 bits).

Foram implementados os seguintes elementos:

- `cache_valid`: indica se existe uma entrada válida na cache.
- `cache_index`: armazena o índice associado à entrada.
- `cache_data`: armazena os dados do fluxo.
- `cache_dirty_mask`: identifica quais palavras foram modificadas e precisam ser gravadas na Flow Table.

O funcionamento foi modificado para verificar inicialmente a cache antes de acessar a Flow Table.

### 1.1. Tratamento de HIT, MISS e COLLISION

- **HIT:** quando o índice e a chave correspondem à entrada armazenada, os contadores e o timestamp final são atualizados diretamente na cache, sem acesso à memória.
- **MISS:** quando é necessário acessar outro índice, a entrada anterior é descarregada caso possua palavras dirty. Em seguida, a nova entrada é carregada da Flow Table. Caso não exista, é inicializada na cache.
- **COLLISION:** quando duas chaves diferentes possuem o mesmo índice, o pacote é descartado e os dados da entrada atualmente armazenada na cache são preservados.

### 1.2. Write-back e controle dirty

Foi implementada a escrita diferida (*write-back*), evitando que cada atualização de pacote seja imediatamente gravada na Flow Table.

A `cache_dirty_mask` controla individualmente as 13 palavras da entrada. Assim, somente as palavras modificadas são gravadas durante o descarregamento.

O write-back ocorre principalmente na troca de índice e antes da varredura iniciada por `pcap_done`.

## 2. Comparação entre as versões

| Característica | Controller anterior | Controller novo com cache |
|---|---|---|
| Armazenamento temporário | Não possuía cache de fluxo. | Possui uma cache interna para uma entrada da Flow Table. |
| Consulta de fluxo | Acessava a Flow Table para consultar os dados. | Verifica primeiro se o fluxo está na cache. |
| Identificação de HIT | Realizava a consulta na Flow Table. | Pode identificar o HIT diretamente na cache. |
| Atualização de HIT | Atualizava os dados na Flow Table. | Atualiza os dados diretamente na cache. |
| Identificação de MISS | Consultava a Flow Table e identificava a entrada inexistente. | Faz o FETCH da entrada e inicializa a cache quando necessário. |
| Tratamento de colisão | Identificava chaves diferentes associadas ao mesmo índice. | Mantém a identificação e descarta o pacote em colisão, sem sobrescrever a cache. |
| Escrita na Flow Table | Realizada durante o processamento do pacote. | Realizada no write-back, quando necessário. |
| Controle de escrita | Operações de escrita associadas ao processamento de cada pacote. | Utiliza `cache_dirty_mask` para controlar quais palavras precisam ser escritas. |
| Troca de fluxo | Consultava e atualizava a entrada correspondente. | Descarrega a cache anterior, quando suja, e busca a nova entrada. |
| Finalização | Realizava a varredura da Flow Table após `pcap_done`. | Descarrega a cache antes de iniciar a varredura. |
| Uso de memória | Dependia diretamente das operações na Flow Table. | Mantém uma entrada adicional em registradores internos. |
| Complexidade de controle | FSM sem gerenciamento de cache. | FSM com estados e controle de validade, índice e palavras modificadas. |

## 3. Testes funcionais

Foi desenvolvido um testbench específico para validar a nova implementação, utilizando um modelo comportamental da Flow Table e um Finalizer simplificado.

Foram realizados 13 cenários de teste:

| Teste | Cenário | Verificações realizadas |
|---|---|---|
| 1 | MISS inicial | Verificação da inicialização dos campos, validade da entrada e marcação das 13 palavras como dirty. |
| 2 | HIT repetido | Verificação da atualização de `packet_count`, `byte_count` e timestamp final diretamente na cache, sem novas leituras ou escritas na Flow Table. |
| 3 | Colisão na cache | Verificação de que uma chave diferente com o mesmo índice é identificada como colisão, sem modificar os dados armazenados. |
| 4 | Troca de índice | Verificação do descarregamento das 13 palavras dirty da entrada anterior antes do carregamento do novo fluxo. |
| 5 | Write-back seletivo | Após carregar um fluxo existente da memória e atualizá-lo, foi verificado que somente as cinco palavras modificadas são gravadas. |
| 6 | Colisão com cache dirty | Verificação de que uma colisão não modifica os dados pendentes de gravação na cache. |
| 7 | Finalização da captura | Verificação do flush da cache após `pcap_done`, seguido da varredura e do envio de três fluxos ao Finalizer. |
| 8 | Segunda varredura | Verificação de que entradas já finalizadas e invalidadas não são enviadas novamente. |
| 9 | HIT após FETCH | Carregamento de uma entrada previamente existente na memória, verificando a atualização dos contadores e a preservação do timestamp inicial. |
| 10 | Colisão após FETCH | Verificação da identificação de colisão após carregar uma entrada existente da Flow Table. |
| 11 | Overflow dos contadores | Verificação da operação dos contadores de 32 bits em aritmética módulo \(2^{32}\). |
| 12 | Reset | Verificação da limpeza dos estados da cache e da máquina de estados após reset. |
| 13 | Processamento após reset | Verificação de um novo MISS e da inicialização correta da entrada após o reset. |

### 3.1. Evidências da simulação

![Controller_cache1](../../docs/images/Controller_cache1.png)

**Figura 1 —** Primeira parte da simulação do Controller com cache, incluindo os testes de MISS, HIT, colisão, troca de índice e write-back seletivo.

![Controller_cache2](../../docs/images/Controller_cache2.png)

**Figura 2 —** Continuação da simulação, incluindo finalização, invalidação, HIT após FETCH, overflow, reset e processamento após reset.

### 3.2. Resultado

A simulação foi executada no Vivado Simulator (XSim), com o seguinte resultado:

```text
TODOS OS TESTES PASSARAM (13 cenarios).
```

Todos os 13 cenários foram aprovados, validando o funcionamento da cache, o controle de escrita, o tratamento de colisões e a integração com o processo de finalização.

## 4. Considerações

A nova implementação reduz os acessos à Flow Table para pacotes pertencentes ao mesmo fluxo, pois as atualizações são realizadas diretamente na cache. A máscara dirty também permite evitar a gravação de palavras que não foram modificadas.

O descarregamento da cache e o FETCH da nova entrada ainda são realizados sequencialmente. Além disso, a implementação continua sem FIFO ou mecanismo completo de `ready/valid` na entrada, portanto pacotes apresentados enquanto o Controller está ocupado ainda podem não ser aceitos.

Como próximas etapas, serão realizados testes comparativos de throughput entre as versões anterior e nova, além da análise dos recursos de hardware e dos resultados de temporização após a síntese.