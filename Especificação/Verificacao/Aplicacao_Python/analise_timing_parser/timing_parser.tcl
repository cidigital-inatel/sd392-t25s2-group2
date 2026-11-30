# Avaliacao preliminar do limite fisico de frequencia do Packet Parser.
# Uso: vivado -mode batch -source timing_parser.tcl -tclargs RTL PART OUT L3 PERIODO
# Cada invocacao analisa UM periodo, evitando contaminacao entre ensaios.
# Sintese OOC (sem IOBUF), implementacao e relatorios de paths reg->reg.

if {[llength $argv] != 5} {
    error "Uso: timing_parser.tcl RTL PART OUT L3 PERIODO_NS"
}
lassign $argv rtl part out l3 ptxt
set rtl [file normalize $rtl]
set out [file normalize $out]
file mkdir $out
if {![file exists $rtl]} { error "Fonte RTL nao encontrada: $rtl" }
if {![string is integer -strict $l3] || ($l3 != 4 && $l3 != 14)} {
    error "L3_OFFSET deve ser 4 ou 14"
}
if {![string is double -strict $ptxt] || $ptxt <= 0} {
    error "Periodo invalido: '$ptxt'"
}
set p [expr {double($ptxt)}]
set freq [expr {1000.0 / $p}]
set label [string map {. p} [format %.3f $p]]
set dir [file join $out "periodo_${label}ns"]
file mkdir $dir

# Linha isolada para o BAT agregar no resumo, com um processo Vivado por periodo.
set csvline [file join $out linha_atual.csv]
if {[file exists $csvline]} {file delete -force $csvline}

set run_failed [catch {
    if {[llength [get_parts -quiet $part]] == 0} {
        error "FPGA_PART nao encontrado neste Vivado: $part"
    }

    set fh [open $rtl r]
    set source_text [read $fh]
    close $fh
    if {[string first {if ((state != IDLE) && drop_packet)} $source_text] < 0 ||
        [string first {drop_packet <= 1'b0;} $source_text] < 0} {
        puts "AVISO: Verifique se este e o Parser corrigido testado anteriormente."
    }

    set xdc [file join $dir "clock_${label}.xdc"]
    set fx [open $xdc w]
    puts $fx "create_clock -name parser_clk -period $p \[get_ports clk\]"
    puts $fx "set_clock_uncertainty 0.100 \[get_clocks parser_clk\]"
    close $fx
    puts "\n===== PERIODO $p ns | [format %.3f $freq] MHz | $part | L3_OFFSET=$l3 ====="
    read_verilog -sv $rtl
    read_xdc $xdc
    synth_design -top packet_parser -part $part -mode out_of_context -generic [list "L3_OFFSET=$l3"]
    report_utilization -file [file join $dir utilizacao_sintese.txt]
    opt_design
    place_design
    phys_opt_design
    route_design
    report_route_status -file [file join $dir status_roteamento.txt]
    report_timing_summary -report_unconstrained -file [file join $dir timing_summary_routed.txt]
    report_timing -delay_type max -max_paths 20 -input_pins -file [file join $dir timing_20_piores.txt]
    report_timing -delay_type min -max_paths 10 -file [file join $dir hold_10_piores.txt]
    report_utilization -file [file join $dir utilizacao_routed.txt]
    check_timing -verbose -file [file join $dir check_timing.txt]
    write_checkpoint -force [file join $dir parser_routed.dcp]

    set regs [all_registers]
    set critical [get_timing_paths -delay_type max -from $regs -to $regs -max_paths 1]
    set holdp [get_timing_paths -delay_type min -from $regs -to $regs -max_paths 1]
    if {[llength $critical] < 1} {
        error "Nenhum caminho reg->reg restrito encontrado; analise inconclusiva"
    }
    set worst [lindex $critical 0]
    set wns [expr {double([get_property SLACK $worst])}]
    if {[llength $holdp] > 0} {
        set whs [expr {double([get_property SLACK [lindex $holdp 0]])}]
    } else {
        set whs 999.0
    }
    set limiting_period [expr {$p - $wns}]
    if {$limiting_period <= 0.0} {
        error "Periodo estimado nao positivo; examine caminhos"
    }
    set fmax [expr {1000.0 / $limiting_period}]
    if {$wns >= 0 && $whs >= 0} {
        set verdict "PASS"
    } else {
        set verdict "FAIL"
    }

    set fc [open [file join $dir caminho_critico_reg2reg.txt] w]
    puts $fc "FPGA: $part | L3_OFFSET=$l3 | periodo: $p ns"
    puts $fc "SLACK de setup (reg->reg): [format %.3f $wns] ns"
    puts $fc "SLACK de hold (reg->reg): [format %.3f $whs] ns"
    puts $fc "Fmax aproximado (reg->reg, mesma implementacao): [format %.3f $fmax] MHz"
    puts $fc "Inicio: [get_property STARTPOINT_PIN $worst]"
    puts $fc "Fim: [get_property ENDPOINT_PIN $worst]"
    puts $fc "Nao inclui os tempos de interface e pinagem do projeto final."
    close $fc
} err details]

set fc [open $csvline w]
if {$run_failed} {
    puts "ERRO no periodo $p ns: $err"
    set ef [open [file join $dir erro_vivado.txt] w]
    puts $ef "ERRO: $err"
    puts $ef [dict get $details -errorinfo]
    close $ef
    puts $fc "$part,$l3,[format %.3f $p],[format %.3f $freq],NA,NA,NA,ERROR"
} else {
    puts "RESULTADO $verdict: WNS(reg-reg)=[format %.3f $wns] ns, WHS(reg-reg)=[format %.3f $whs] ns, Fmax aproximado=[format %.3f $fmax] MHz"
    puts $fc "$part,$l3,[format %.3f $p],[format %.3f $freq],[format %.3f $wns],[format %.3f $whs],[format %.3f $fmax],$verdict"
}
close $fc
puts "Resultado: $csvline"
puts "AVISO: Fmax OOC e preliminar; para limite real faca timing do top integrado com IO constraints."
if {$run_failed} {exit 2}
exit 0
