@echo off
setlocal
cd /d "%~dp0.."

if not exist "entrada\teste.pcap" (
  echo ERRO: Extraia simulacao_vivado dentro da pasta APLICACAO_REFERENCIA_TESTE_PCAP.
  exit /b 1
)
if not exist "saida\parser_esperado.mem" (
  echo ERRO: Execute py simulacao_vivado\gerar_parser_esperado.py
  exit /b 1
)
if not exist "simulacao_vivado\rtl_github\top_extracao_features_entrada_xsim_compat.sv" (
  echo ERRO: Execute py simulacao_vivado\preparar_rtl_github.py
  exit /b 1
)
where xvlog >nul 2>&1
if errorlevel 1 (
  echo ERRO: xvlog nao esta no PATH. Abra o Vivado Tcl Shell ou execute settings64.bat do Vivado.
  exit /b 1
)

echo [1/3] V2 - Compilando RTL e testbench com xvlog...
call xvlog -sv ^
 "simulacao_vivado\rtl_github\packet_parser.sv" ^
 "simulacao_vivado\rtl_github\flow_identification_unit.sv" ^
 "simulacao_vivado\rtl_github\hash_unit.sv" ^
 "simulacao_vivado\rtl_github\fiu_hash_top.sv" ^
 "simulacao_vivado\rtl_github\controller_base.sv" ^
 "simulacao_vivado\rtl_github\flow_table.sv" ^
 "simulacao_vivado\rtl_github\flow_finalizer.sv" ^
 "simulacao_vivado\rtl_github\top_extracao_features_entrada_xsim_compat.sv" ^
 "simulacao_vivado\tb_teste_pcap_oficial.sv"
if errorlevel 1 (
  echo ERRO: Falha na compilacao com xvlog. Consulte xvlog.log.
  exit /b 1
)

echo [2/3] Elaborando com xelab...
call xelab tb_teste_pcap_oficial -s tb_teste_pcap_oficial_sim -debug typical -timescale 1ns/1ps
if errorlevel 1 (
  echo ERRO: Falha na elaboracao com xelab. Consulte elaborate.log ou xelab.log.
  exit /b 1
)

echo [3/3] Simulando PCAP oficial com XSim...
call xsim tb_teste_pcap_oficial_sim -R -testplusarg "GAP_CLOCKS=120"
if errorlevel 1 (
  echo ERRO: Falha na simulacao com xsim. Consulte xsim.log.
  exit /b 1
)

echo.
echo SIMULACAO FINALIZADA. Compare usando:
echo py comparar_com_hdl.py --observado features_observadas_hdl.mem
exit /b 0
