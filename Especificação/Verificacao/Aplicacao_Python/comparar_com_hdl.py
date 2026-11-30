#!/usr/bin/env python3
"""Compara .mem ou CSV observado do HDL com vetores esperados do modelo Python.

Uso: py comparar_com_hdl.py --esperado saida/feature_vectors_esperados.mem --observado minhas_saidas.mem
Aceita uma linha por vetor hexadecimal de 248 bits (62 caracteres), com/sem prefixo 0x.
Nao trata prints arbitrarios do XSim como arquivo de vetores.
"""
import argparse
from collections import Counter
import csv
from pathlib import Path


def carregar(path:Path)->list[str]:
    if path.suffix.lower()=='.csv':
        with path.open(newline='',encoding='utf-8-sig') as f:
            reader=csv.DictReader(f)
            if 'feature_vector_hex' not in (reader.fieldnames or []):
                raise ValueError('CSV sem a coluna feature_vector_hex')
            linhas=[r['feature_vector_hex'] for r in reader]
    else:
        linhas=path.read_text(encoding='utf-8-sig').splitlines()
    res=[]
    for i,v in enumerate(linhas,1):
        v=v.strip().lower()
        if not v or v.startswith('#') or v.startswith('//'):
            continue
        if v.startswith('0x'): v=v[2:]
        if len(v)>62 or not v or any(x not in '0123456789abcdef' for x in v):
            raise ValueError(f'Vetor invalido no registro {i}: {v[:75]}')
        res.append(v.zfill(62))
    return res


def comparar(expected:list[str],actual:list[str],sem_ordem:bool=False)->list[str]:
    erros=[]
    if len(expected)!=len(actual):
        erros.append(f'Quantidade de vetores: esperado={len(expected)}, recebido={len(actual)}')
    if sem_ordem:
        ce,ca=Counter(expected),Counter(actual)
        for v,n in sorted((ce-ca).items()): erros.append(f'Esperado e ausente ({n}x): {v}')
        for v,n in sorted((ca-ce).items()): erros.append(f'Nao esperado ({n}x): {v}')
    else:
        for i,(e,a) in enumerate(zip(expected,actual),1):
            if e!=a:
                erros.append(f'Vetor {i}: esperado={e}, recebido={a}')
    return erros


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--esperado',type=Path,default=Path(__file__).resolve().parent/'saida'/'feature_vectors_esperados.mem')
    p.add_argument('--observado',type=Path,required=True)
    p.add_argument('--sem-ordem',action='store_true',help='Compara multiconjuntos, preservando duplicatas')
    args=p.parse_args()
    ex,ob=carregar(args.esperado),carregar(args.observado)
    dif=comparar(ex,ob,args.sem_ordem)
    if dif:
        print(f'FAIL: {len(dif)} diferencas detectadas')
        for msg in dif[:20]:print(' -',msg)
        if len(dif)>20:print(f' ... mais {len(dif)-20} diferencas')
        raise SystemExit(1)
    print(f'PASS: {len(ex)} vetores identicos' + (' (ordem ignorada)' if args.sem_ordem else ' (ordem da varredura)'))


if __name__=='__main__':
    main()
