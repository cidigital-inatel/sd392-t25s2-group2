@echo off
setlocal EnableExtensions EnableDelayedExpansion
REM Coloque esta pasta teste_estresse DENTRO de APLICACAO_REFERENCIA_TESTE_PCAP.
cd /d "%~dp0.."
set "MEIA_FASE_NS=%~1"
if "%MEIA_FASE_NS%"=="" set "MEIA_FASE_NS=5"
set "STRESS_DIR=teste_estresse"
set "SAIDA=stress_saida"
if not exist "%SAIDA%" mkdir "%SAIDA%"
if not exist "simulacao_vivado\tb_teste_pcap_oficial.sv" (
  echo ERRO: Execute na pasta APLICACAO_REFERENCIA_TESTE_PCAP\teste_estresse.
  exit /b 1
)
if not exist "saida\parser_esperado.mem" (
  echo ERRO: Falta saida\parser_esperado.mem. Execute o preparo de referencias, nao o preparo RTL.
  exit /b 1
)
where xvlog >nul 2>&1
if errorlevel 1 (
  echo ERRO: xvlog nao encontrado no PATH. Abra o Vivado Tcl Shell.
  exit /b 1
)

py "%STRESS_DIR%\gerar_tb_estresse.py" --source "simulacao_vivado\tb_teste_pcap_oficial.sv" --output "%STRESS_DIR%\tb_teste_pcap_estresse.sv"
if errorlevel 1 exit /b 1

echo [1/3] Compilando RTL (sem alterar copias)...
call xvlog -sv ^
 "simulacao_vivado\rtl_github\packet_parser.sv" ^
 "simulacao_vivado\rtl_github\flow_identification_unit.sv" ^
 "simulacao_vivado\rtl_github\hash_unit.sv" ^
 "simulacao_vivado\rtl_github\fiu_hash_top.sv" ^
 "simulacao_vivado\rtl_github\controller_base.sv" ^
 "simulacao_vivado\rtl_github\flow_table.sv" ^
 "simulacao_vivado\rtl_github\flow_finalizer.sv" ^
 "simulacao_vivado\rtl_github\top_extracao_features_entrada_xsim_compat.sv" ^
 "%STRESS_DIR%\tb_teste_pcap_estresse.sv" > "%SAIDA%\compile.log" 2>&1
if errorlevel 1 (
  echo ERRO: compilacao falhou. Veja %SAIDA%\compile.log
  type "%SAIDA%\compile.log"
  exit /b 1
)

echo [2/3] Elaborando testbench de estresse...
call xelab tb_teste_pcap_estresse -s tb_pcap_estresse_sim -debug typical -timescale 1ns/1ps > "%SAIDA%\elab.log" 2>&1
if errorlevel 1 (
  echo ERRO: elaboracao falhou. Veja %SAIDA%\elab.log
  type "%SAIDA%\elab.log"
  exit /b 1
)

echo [3/3] Testando os gaps: 40, 20, 10, 5, 2, 1, 0 (clock %MEIA_FASE_NS% + %MEIA_FASE_NS% ns)
echo gap,half_period_ns,sim_pass,features_pass>"%SAIDA%\resumo_gap.csv"
set /a N_FAIL=0
for %%G in (40 20 10 5 2 1 0) do (
  echo.
  echo ===== GAP %%G =====
  set "OBS=%SAIDA%/features_gap%%G_half%MEIA_FASE_NS%.mem"
  set "CSV=%SAIDA%/features_gap%%G_half%MEIA_FASE_NS%.csv"
  set "LOG=%SAIDA%\log_gap%%G_half%MEIA_FASE_NS%.txt"
  call xsim tb_pcap_estresse_sim -R ^
   -testplusarg "GAP_CLOCKS=%%G" ^
   -testplusarg "HALF_PERIOD_NS=%MEIA_FASE_NS%" ^
   -testplusarg "OBSERVED_MEM=!OBS!" ^
   -testplusarg "OBSERVED_CSV=!CSV!" >"!LOG!" 2>&1
  set "XSIM_RC=!errorlevel!"
  findstr /C:"PASS: teste.pcap oficial verificado contra referencias Python" "!LOG!" >nul
  set "SIM_RC=!errorlevel!"
  set "SIM_OK=0"
  if "!XSIM_RC!"=="0" if "!SIM_RC!"=="0" set "SIM_OK=1"
  set "CMP_OK=0"
  if "!SIM_OK!"=="1" (
    py comparar_com_hdl.py --observado "!OBS!" >>"!LOG!" 2>&1
    if not errorlevel 1 set "CMP_OK=1"
  )
  REM Compara os dois criterios juntos: assim o ELSE tambem executa
  REM quando SIM_OK=0. Na versao anterior, a falha podia nao ser contada.
  if "!SIM_OK!!CMP_OK!"=="11" (
    echo GAP %%G: PASS - parser, integracao e 1099 vetores
  ) else (
    echo GAP %%G: FAIL - ver !LOG! - xsim_rc=!XSIM_RC! sim_ok=!SIM_OK! features_ok=!CMP_OK!
    set /a N_FAIL+=1
  )
  echo %%G,%MEIA_FASE_NS%,!SIM_OK!,!CMP_OK!>>"%SAIDA%\resumo_gap.csv"
)

echo.
echo ===== RESUMO =====
type "%SAIDA%\resumo_gap.csv"
echo.
echo Logs e MEMs em: %CD%\%SAIDA%
if !N_FAIL! GTR 0 (
  echo RESULTADO: !N_FAIL! gaps com falha. NAO usar o limite inferior sem corrigir o RTL.
  exit /b 1
)
echo RESULTADO: TODOS os gaps testados PASSARAM nesta simulacao funcional.
exit /b 0
