# Análise preliminar do limite de frequência física — Packet Parser

## Objetivo

Medir o *timing* **após posicionamento e roteamento** do `packet_parser.sv` corrigido, no Vivado 2025.2. O resultado é uma **estimativa física do limite interno registrador→registrador** do Parser; **não** representa automaticamente o Fmax do sistema integrado nem a frequência garantida numa placa real.

Esta análise complementa os testes funcionais e de estresse realizados com GAP 40/20/10/5/2/1/0 a 100 MHz. Passar em simulação funcional não comprova timing físico.

## Qual FPGA será usada?

O projeto `Especificação/Extracao de Features/controller/controller.xpr` do repositório possui a part `xc7z010iclg225-1L`. O script adota **essa part apenas como configuração inicial**, pois ela apareceu no projeto do Controller — **não há confirmação de que seja a FPGA final do Packet Parser**. Se a FPGA do TCC for diferente, **substitua pelo código exato da sua placa**. Compare também *speed grade*.

## Preparação no Windows

Extraia a pasta `analise_timing_parser` diretamente dentro de:

`C:\Users\Dell\OneDrive\Documentos\aplicacao_python_tcc\APLICACAO_REFERENCIA_TESTE_PCAP`

A fonte RTL **não será substituída**. A análise lê automaticamente o arquivo já corrigido em:

`simulacao_vivado\rtl_github\packet_parser.sv`

Abra um prompt com Vivado no PATH (por exemplo, **Vivado 2025.2 Command Prompt**). Em PowerShell:

```powershell
cd 'C:\Users\Dell\OneDrive\Documentos\aplicacao_python_tcc\APLICACAO_REFERENCIA_TESTE_PCAP'
vivado -version
.\analise_timing_parser\rodar_timing_parser.bat
```

Isso sintetiza e implementa o Parser, para `L3_OFFSET=14`, com períodos de **10, 8, 6, 5, 4 e 3 ns** (100; 125; 166,7; 200; 250; 333,3 MHz), em seis execuções independentes.

Para indicar **outro modelo de FPGA** e os parâmetros:

```powershell
.\analise_timing_parser\rodar_timing_parser.bat xc7z010iclg225-1L 14 "10,8,6,5,4,3"
```

Para testar a variante `L3_OFFSET=4` (DLT_NULL/loopback):

```powershell
.\analise_timing_parser\rodar_timing_parser.bat xc7z010iclg225-1L 4 "10,8,6,5,4,3"
```

**Observação:** a execução usa `timing_parser_saida` como pasta de resultados. Execute um valor de L3_OFFSET por vez; a segunda execução sobrescreve o CSV anterior — renomeie a pasta de resultados antes de rodar outra variante.

## Saídas

- `timing_parser_saida\resumo_fmax.csv`: período solicitado, frequência-alvo, WNS de setup, WHS de hold, Fmax aproximado, PASS/FAIL por período.
- `timing_parser_saida\periodo_XXns\timing_summary_routed.txt`: relatório de timing após roteamento.
- `...\caminho_critico_reg2reg.txt`: caminho reg→reg de pior setup e Fmax aproximado.
- `...\timing_20_piores.txt`: caminhos críticos para diagnóstico.
- `...\check_timing.txt`: alerta para caminhos sem restrições.
- `...\utilizacao_routed.txt`: recursos lógicos.
- `...\parser_routed.dcp`: checkpoint, inspecionável no Vivado.

## Como interpretar

- **WNS >= 0**: requisitos de setup foram atendidos **nos caminhos internos reg→reg examinados** para aquele período.
- **WHS >= 0**: requisitos de hold foram atendidos no mesmo conjunto de caminhos.
- **FAIL**: pelo menos um desses requisitos foi violado.
- **ERROR**: a execução de síntese/implementação/relatórios falhou — não é possível concluir PASS/FAIL.
- **Fmax aproximado**: calculado a partir de `1000/(periodo_ns - WNS_ns)`. É uma extrapolação local da implementação daquele ensaio, não uma promessa de operação a essa frequência.

Se 5 ns passar, há evidência de que o núcleo atinge 200 MHz **na implementação OOC e restrições escolhidas**. Se 4 ns falhar, o limite está *entre os pontos de teste*; podemos refinar a busca, por exemplo com 4.5/4.75 ns, repetindo a implementação.

## Limitações importantes

1. **OOC (out-of-context):** a síntese não insere IBUF/OBUF para as muitas portas do Parser. Isso permite realizar posicionamento/roteamento sem exceder a quantidade de pinos físicos do encapsulamento. A conclusão vale para **lógica interna**; não há atribuição de pinos, orçamento de entrada/saída nem clocks físicos reais.
2. O script adiciona **0,100 ns de incerteza de clock**, um pressuposto de laboratório. Ajuste-o de acordo com a fonte de clock do projeto real.
3. **Sem `set_input_delay`/`set_output_delay`:** os caminhos de entrada→registro, registro→saída e entrada→saída **não estão completos para sign-off**. Analise `check_timing.txt` e a seção de caminhos não restringidos.
4. Um módulo com muitas portas paralelas **não pode ser conectado diretamente aos pinos de qualquer FPGA pequena**; na aplicação real ele é parte de um `top` com interface interna.
5. Para uma **garantia de frequência do produto**, implemente o design integrado, com a FPGA/placa correta, relógios, pinos, interfaces, atrasos e condições de operação reais. Inspecione `report_timing_summary` após o roteamento e cumpra setup e hold. Faça também teste em hardware.
6. Este material não traz medidas de Fmax: **as execuções devem ser realizadas no seu Vivado**. O script não modifica o RTL.

## O que enviar para análise

Envie `timing_parser_saida\resumo_fmax.csv` e o arquivo `caminho_critico_reg2reg.txt` do menor período que passar e do primeiro que falhar. Se aparecer `ERROR`, envie `erro_vivado.txt` e as últimas linhas do console.

## Referências

- AMD, **Vivado 2025.2 UG906**, Report Timing Summary: https://docs.amd.com/r/2025.2-English/ug906-vivado-design-analysis/Report-Timing-Summary
- AMD, **UG835**, comando `synth_design`, opção `-mode out_of_context`: https://docs.amd.com/r/2023.2-English/ug835-vivado-tcl-commands/synth_design
- AMD, **UG903**, uso de constraints: https://docs.amd.com/r/2024.2-English/ug903-vivado-using-constraints/Timing-Constraints
