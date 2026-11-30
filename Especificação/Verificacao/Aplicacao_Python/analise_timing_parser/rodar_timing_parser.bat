@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM Analise fisica preliminar do Packet Parser, usando fonte RTL local corrigida.
REM Sintaxe: rodar_timing_parser.bat [FPGA_PART] [L3_OFFSET] [PERIODOS_NS]
REM Exemplo: rodar_timing_parser.bat xc7z010iclg225-1L 14 "10,8,6,5,4,3"

set "ROOT=%~dp0.."
for %%I in ("%ROOT%") do set "ROOT=%%~fI"
set "RTL=%ROOT%\simulacao_vivado\rtl_github\packet_parser.sv"
set "OUT=%ROOT%\timing_parser_saida"
set "TCL=%~dp0timing_parser.tcl"

set "PART=%~1"
if "%PART%"=="" set "PART=xc7z010iclg225-1L"
set "L3=%~2"
if "%L3%"=="" set "L3=14"
set "PERIODS=%~3"
if "%PERIODS%"=="" set "PERIODS=10,8,6,5,4,3"

if not exist "%RTL%" (
  echo ERRO: RTL nao encontrado: "%RTL%"
  exit /b 2
)
where vivado >nul 2>nul
if errorlevel 1 (
  echo ERRO: comando 'vivado' nao localizado no PATH.
  echo Abra o Vivado 2025.2 Command Prompt ou adicione a pasta bin do Vivado ao PATH.
  exit /b 3
)
if not exist "%OUT%" mkdir "%OUT%"
if errorlevel 1 exit /b 4

set "SUMMARY=%OUT%\resumo_fmax.csv"
> "%SUMMARY%" echo fpga_part,l3_offset,periodo_ns,frequencia_alvo_mhz,wns_setup_reg2reg_ns,whs_hold_reg2reg_ns,fmax_estimado_mhz,resultado
set /a FAILURES=0

echo ==========================================================
echo ANALISE PRELIMINAR DE TIMING FISICO - PACKET PARSER
echo ==========================================================
echo RTL:         %RTL%
echo FPGA:        %PART%
echo L3_OFFSET:   %L3%
echo Periodos ns: %PERIODS%
echo OOC: caminhos internos registrador-registrador.
echo ==========================================================
cd /d "%ROOT%"
REM Cada periodo executa em processo Vivado NOVO, evitando fontes/XDC acumulados.
for %%P in (%PERIODS:,= %) do (
  echo.
  echo ===== Analise para periodo %%P ns =====
  if exist "%OUT%\linha_atual.csv" del /q "%OUT%\linha_atual.csv" >nul 2>nul
  vivado -mode batch -nojournal -nolog -source "%TCL%" -tclargs "%RTL%" "%PART%" "%OUT%" "%L3%" "%%P"
  if errorlevel 1 set /a FAILURES+=1 >nul
  if exist "%OUT%\linha_atual.csv" (
    type "%OUT%\linha_atual.csv" >> "%SUMMARY%"
  ) else (
    >> "%SUMMARY%" echo %PART%,%L3%,%%P,NA,NA,NA,NA,ERROR
    set /a FAILURES+=1 >nul
  )
)
echo.
echo ================= RESUMO =================
type "%SUMMARY%"
echo ==========================================
echo Resultados: "%SUMMARY%"
echo Relatorios de cada periodo: "%OUT%\periodo_XXns\"
echo ATENCAO: Analise OOC nao substitui timing do projeto final com pinos e interfaces.
if not "%FAILURES%"=="0" (
  echo AVISO: %FAILURES% etapa(s) com erro de execucao. Consulte erro_vivado.txt.
  exit /b 5
)
exit /b 0
