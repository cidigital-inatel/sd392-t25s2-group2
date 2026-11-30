#!/usr/bin/env python3
"""Obtem SOMENTE os fontes existentes do RTL no GitHub (sem push/alteracao remota).
Cria uma variante LOCAL compatibilizada do Top, como na campanha anterior XSim.
"""
from __future__ import annotations
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import quote
from urllib.request import urlopen

OUT = Path(__file__).resolve().parent / "rtl_github"
ROOT_URL = "https://raw.githubusercontent.com/cidigital-inatel/sd392-t25s2-group2/"
COMMIT_API = "https://api.github.com/repos/cidigital-inatel/sd392-t25s2-group2/commits/main"
FEATURES = "Especificação/Extracao de Features/"
ARQUIVOS = {
    "packet_parser.sv": "rtl/packet_parser/packet_parser.sv",
    "flow_identification_unit.sv": FEATURES + "flow_identification_unit.sv",
    "hash_unit.sv": FEATURES + "hash_unit.sv",
    "fiu_hash_top.sv": FEATURES + "fiu_hash_top.sv",
    "controller_base.sv": FEATURES + "controller_base.sv",
    "flow_table.sv": FEATURES + "flow_table.sv",
    "flow_finalizer.sv": FEATURES + "flow_finalizer.sv",
    "top_extracao_features_entrada_original.sv": FEATURES + "top_extracao_features_entrada.sv",
}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    with urlopen(COMMIT_API, timeout=35) as resp:
        commit = json.load(resp)["sha"]
    print("GitHub main - commit fixado nesta execucao:", commit)
    manifesto = ["Repositorio: cidigital-inatel/sd392-t25s2-group2", f"Commit: {commit}"]
    for nome, rel in ARQUIVOS.items():
        url = ROOT_URL + commit + "/" + quote(rel, safe="/")
        with urlopen(url, timeout=35) as resp:
            dados = resp.read()
        (OUT / nome).write_bytes(dados)
        hash_local = hashlib.sha256(dados).hexdigest()
        manifesto.append(f"{nome} | {rel} | SHA256 {hash_local}")
        print(f"RTL: {nome} | {hash_local[:12]} | commit {commit[:12]}")

    (OUT / "ORIGEM_GITHUB.txt").write_text("\n".join(manifesto) + "\n", encoding="utf-8")
    entrada = (OUT / "top_extracao_features_entrada_original.sv").read_text(encoding="utf-8")
    if "module top_extracao_features_com_entrada" not in entrada:
        raise ValueError("Top do GitHub mudou: revisar nomes de instancia e portas")

    # Contorno LOCAL para erro de compilacao XSim junto com default_nettype none.
    # Nao altera conexoes nem logica funcional. Nao modifica o GitHub.
    corrigido, substituicoes = re.subn(
        r"(?m)^(\s*input\s+)logic\b", r"\1wire logic", entrada)
    (OUT / "top_extracao_features_entrada_xsim_compat.sv").write_text(corrigido, encoding="utf-8")
    print("Top local XSim: 'input logic' -> 'input wire logic' | ajustes:", substituicoes)
    print("ATENCAO: esta integracao e com Top local de compatibilidade, nao Top oficial validado sem ajustes")
    print("Apenas a variante *_xsim_compat.sv sera usada na compilacao (nao compilar ambos os Top).")


if __name__ == "__main__":
    main()
