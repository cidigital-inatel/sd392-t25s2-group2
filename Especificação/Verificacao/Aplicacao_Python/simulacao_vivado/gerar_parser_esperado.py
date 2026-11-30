#!/usr/bin/env python3
"""Gera 201-bit/linha para checar metadados do Parser pacote a pacote.

Fonte unica: resultados do modelo Python calculados do teste.pcap oficial.
Este arquivo NAO gera resultados observados do hardware; apenas expectativa.
"""
from __future__ import annotations
import csv
import hashlib
import ipaddress
import json
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
ENTRADA = APP / "entrada" / "teste.pcap"
PACOTES = APP / "saida" / "resultado_por_pacote.csv"
RESUMO = APP / "saida" / "resumo.json"
FEATURES = APP / "saida" / "feature_vectors_esperados.mem"
DESTINO = APP / "saida" / "parser_esperado.mem"


def verificar_origem() -> dict:
    for path in (ENTRADA, PACOTES, RESUMO, FEATURES):
        if not path.is_file():
            raise FileNotFoundError(f"Arquivo ausente: {path}. Execute 'py modelo_referencia_pcap.py' primeiro.")
    resumo = json.loads(RESUMO.read_text(encoding="utf-8"))
    sha = hashlib.sha256(ENTRADA.read_bytes()).hexdigest()
    if sha != resumo.get("sha256"):
        raise ValueError("O PCAP mudou depois da geracao do modelo Python; execute-o novamente.")
    vetores = [x.strip() for x in FEATURES.read_text(encoding="ascii").splitlines() if x.strip()]
    if len(vetores) != resumo["vetores_esperados"]:
        raise ValueError("MEM de features nao coincide com o resumo do modelo Python.")
    return resumo


def empacotar(r: dict) -> int:
    # Ordem exata do Parser e da FIU: IPs, portas, protocolo, length, timestamp.
    componentes = (
        (int(ipaddress.IPv4Address(r["src_ip"])), 32),
        (int(ipaddress.IPv4Address(r["dst_ip"])), 32),
        (int(r["src_port"]), 16),
        (int(r["dst_port"]), 16),
        (int(r["protocol"]), 8),
        (int(r["packet_length"]), 16),
        (int(r["timestamp_tod_hex"], 16), 80),
    )
    packed = 0
    for v, n in componentes:
        if not 0 <= v < (1 << n):
            raise ValueError(f"Valor fora de {n} bits: {v}")
        packed = (packed << n) | v
    assert packed.bit_length() <= 200
    return (1 << 200) | packed


def main() -> None:
    resumo = verificar_origem()
    aceitos = 0
    linhas: list[str] = []
    with PACOTES.open(newline="", encoding="utf-8-sig") as f:
        for i, r in enumerate(csv.DictReader(f), 1):
            if int(r["indice"]) != i:
                raise ValueError(f"Sequencia P##### interrompida no registro {i}")
            if r["tuser"] != "1":
                raise ValueError(f"TUSER para P{i:05d} nao e 1; TB oficial usa TUSER=1")
            if r["status_parser"] == "ACEITO":
                codigo = empacotar(r)
                aceitos += 1
            else:
                codigo = 0
            linhas.append(f"{codigo:051x}")  # 201 bits, em 51 digitos hex.
    if len(linhas) != resumo["quantidade_pacotes"]:
        raise ValueError("Quantidade de registros nao confere com o resumo")
    if aceitos != resumo["aceitos_no_parser"]:
        raise ValueError("Quantidade de aceitos nao confere com o resumo")
    DESTINO.write_text("\n".join(linhas) + "\n", encoding="ascii")
    print("Arquivo de verificacao do Parser:", DESTINO)
    print("Pacotes:",len(linhas),"| Aceitos:",aceitos,"| Descartados:",len(linhas)-aceitos)
    print("Vetores finais esperados:",resumo["vetores_esperados"])
    print("Origem mantida: entrada/teste.pcap (sem modificacao)")


if __name__ == "__main__":
    main()
