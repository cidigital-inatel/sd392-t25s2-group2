#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Aplicacao de referencia da verificacao TCC: PCAP oficial -> 5-tupla -> Flow Table -> features.

Contrato obtido do RTL existente da equipe, sem alterar o projeto RTL:
  flow_key = {src_ip[31:0], dst_ip[31:0], src_port[15:0], dst_port[15:0], protocol[7:0]}
  hash = CRC16/CCITT-FALSE (13 bytes, MSB primeiro)
  colisao = descartar pacote da chave concorrente e preservar entrada existente
  packet_count = numero de pacotes aceitos no slot (32 bits)
  byte_count = soma de IPv4 Total Length (32 bits)
  duration = ToD de 80 bits (48 segundos + 32 nanossegundos)
  feature_vector = {flow_key(104), packet_count(32), byte_count(32), duration(80)}

A leitura PCAP classica/normalizacao DLT_NULL usa as decisoes presentes no
codigo_pcap_para_txt_comeco_mac.py existente em Especificacao/Verificacao.
A extracao de campos segue rtl/packet_parser/packet_parser.sv.

Nao confundir: este MODELO EM SOFTWARE nao comprova a simulacao HDL.
"""
from __future__ import annotations
import argparse
from collections import Counter
import csv
from dataclasses import dataclass
import hashlib
import ipaddress
import json
from pathlib import Path
import struct
import sys
from typing import Iterator

DLT_NULL = 0
DLT_EN10MB = 1
MAC_DESTINO = bytes.fromhex('020000000002')
MAC_ORIGEM = bytes.fromhex('020000000001')
MAX32 = (1 << 32) - 1
MAX48 = (1 << 48) - 1


@dataclass(frozen=True)
class PcapHeader:
    endian: str
    nano: bool
    linktype: int
    snaplen: int
    magic: bytes


@dataclass(frozen=True)
class Registro:
    indice: int
    sec: int
    fracao: int
    sec_tod: int
    ns_tod: int
    incl_len: int
    orig_len: int
    bruto: bytes

    @property
    def tod_hex(self) -> str:
        return f'{((self.sec_tod << 32) | self.ns_tod):020x}'


class LeitorPcap:
    """Leitor deterministico de PCAP classico, com bytes/timestamps sem arredondar."""
    def __init__(self, arquivo: Path):
        self.arquivo = Path(arquivo)
        self.header: PcapHeader | None = None

    def __iter__(self) -> Iterator[Registro]:
        with self.arquivo.open('rb') as f:
            h = f.read(24)
            if len(h) != 24:
                raise ValueError('Cabecalho PCAP ausente/incompleto')
            formatos = {
                b'\xd4\xc3\xb2\xa1': ('<', False),
                b'\xa1\xb2\xc3\xd4': ('>', False),
                b'\x4d\x3c\xb2\xa1': ('<', True),
                b'\xa1\xb2\x3c\x4d': ('>', True),
            }
            if h[:4] not in formatos:
                raise ValueError('Nao e PCAP classico valido (pcapng nao suportado)')
            endian, nano = formatos[h[:4]]
            major, minor, _, _, snaplen, linktype = struct.unpack(endian+'HHIIII', h[4:])
            if (major, minor) != (2, 4) or linktype not in (DLT_NULL, DLT_EN10MB):
                raise ValueError(f'PCAP nao suportado: versao={major}.{minor} DLT={linktype}')
            self.header = PcapHeader(endian, nano, linktype, snaplen, h[:4])
            indice = 0
            while True:
                ph = f.read(16)
                if not ph:
                    break
                if len(ph) != 16:
                    raise ValueError(f'Cabecalho de registro incompleto apos pacote {indice}')
                sec, frac, incl, orig = struct.unpack(endian+'IIII', ph)
                if incl > snaplen or incl > orig:
                    raise ValueError(f'Registro {indice+1} com comprimento invalido: {incl}/{orig}/{snaplen}')
                data = f.read(incl)
                if len(data) != incl:
                    raise ValueError(f'Registro {indice+1} truncado no proprio arquivo')
                if frac >= (1_000_000_000 if nano else 1_000_000):
                    raise ValueError(f'Timestamp fracionario invalido no registro {indice+1}')
                indice += 1
                yield Registro(indice, sec, frac, sec, frac if nano else frac*1000, incl, orig, data)



def iterar_registros_scapy(arquivo: Path) -> Iterator[Registro]:
    """Le o PCAP com Scapy e confere bytes/ordem contra o cabecalho original.

    O leitor classico preserva os campos exatos sec/fracao (sem perda por float);
    RawPcapReader da Scapy valida a leitura real dos dados capturados.
    """
    try:
        from scapy.utils import RawPcapReader
    except ImportError as exc:
        raise RuntimeError(
            'Scapy nao instalada. Execute: py -m pip install -r requirements.txt '
            'ou use --leitor nativo para a leitura independente.'
        ) from exc
    from itertools import zip_longest

    leitor_exato = LeitorPcap(arquivo)
    with RawPcapReader(str(arquivo)) as reader:
        for indice, (registro, pacote_scapy) in enumerate(
            zip_longest(leitor_exato, reader, fillvalue=None), start=1
        ):
            if registro is None or pacote_scapy is None:
                raise ValueError(f'Divergencia na contagem dos registros Scapy (indice {indice})')
            bytes_scapy, metadados_scapy = pacote_scapy
            if bytes_scapy != registro.bruto:
                raise ValueError(f'Scapy e leitor classico discordam nos bytes do registro {indice}')
            if getattr(metadados_scapy, 'sec', registro.sec) != registro.sec:
                raise ValueError(f'Scapy e cabecalho PCAP discordam no segundo do registro {indice}')
            yield registro

def familia_null(quadro: bytes) -> int | None:
    if len(quadro) < 4:
        return None
    lo, hi = struct.unpack('<I', quadro[:4])[0], struct.unpack('>I', quadro[:4])[0]
    for v in (lo, hi):
        if v in (2, 24, 28, 30):
            return v
    return None


def normalizar_ethernet(bruto: bytes, dlt: int) -> tuple[bytes, str]:
    """DLT_NULL -> Ethernet II, exatamente com MACs sinteticos do script da equipe."""
    if dlt == DLT_EN10MB:
        return bruto, 'eth_original'
    if dlt != DLT_NULL:
        raise ValueError('DLT nao suportado')
    familia = familia_null(bruto)
    if familia is None:
        return MAC_DESTINO+MAC_ORIGEM+b'\x00\x00'+bruto[4:], 'familia_null_desconhecida'
    ip = bruto[4:]
    if familia == 2:
        ethertype = b'\x08\x00'
    elif familia in (24, 28, 30):
        ethertype = b'\x86\xdd'
    else:
        ethertype = b'\x00\x00'
    return MAC_DESTINO+MAC_ORIGEM+ethertype+ip, 'loopback_convertido'


def parse_como_parser(quadro_eth: bytes) -> tuple[dict | None, str]:
    """Predicado do RTL para quadros completos, sem inventar checksum ou tamanho minimo TCP.

    O Parser atual verifica >=4 bytes de portas L4, nao o checksum nem se todos
    os bytes do Total Length IPv4 foram recebidos. Isso pode aceitar pacotes
    curtos que um parser de rede estrito rejeitaria. O campo comprimento usa
    o IPv4 Total Length, e nao o comprimento Ethernet.
    """
    if len(quadro_eth) < 14:
        return None, 'quadro_menor_que_ethernet'
    if quadro_eth[12:14] != b'\x08\x00':
        return None, 'ethertype_nao_ipv4'
    ip = quadro_eth[14:]
    if len(ip) < 20:
        return None, 'cabecalho_ipv4_incompleto'
    v, ihl = ip[0] >> 4, ip[0] & 15
    if v != 4 or ihl < 5:
        return None, 'versao_ou_ihl_invalido'
    ihl_bytes = ihl*4
    if len(ip) < ihl_bytes:
        return None, 'opcoes_ipv4_incompletas'
    frag = int.from_bytes(ip[6:8], 'big')
    if (frag & 0x2000) or (frag & 0x1FFF):
        return None, 'ipv4_fragmentado'
    protocolo = ip[9]
    if protocolo not in (6,17):
        return None, 'protocolo_nao_tcp_udp'
    if len(ip) < ihl_bytes+4:
        return None, 'portas_l4_incompletas'
    total_len = int.from_bytes(ip[2:4], 'big')
    s_ip, d_ip = ip[12:16], ip[16:20]
    sp, dp = struct.unpack('>HH', ip[ihl_bytes:ihl_bytes+4])
    key = s_ip+d_ip+struct.pack('>HHB', sp,dp,protocolo)
    return {
        'src_ip': str(ipaddress.IPv4Address(s_ip)),
        'dst_ip': str(ipaddress.IPv4Address(d_ip)),
        'src_port': sp, 'dst_port': dp, 'protocol': protocolo,
        'packet_length':total_len, 'flow_key_hex':key.hex(),
        'hash_index':crc16_ccitt_false(key),
        'advertencia': 'total_length_excede_bytes_capturados' if len(ip)<total_len else '',
    }, 'aceito_parser'


def crc16_ccitt_false(data: bytes) -> int:
    crc = 0xffff
    for byte in data:
        crc ^= (byte << 8)
        for _ in range(8):
            crc = (((crc << 1) ^ 0x1021) if (crc & 0x8000) else (crc << 1)) & 0xffff
    return crc


def diferenca_tod(first_s: int, first_ns: int, last_s: int, last_ns: int) -> tuple[int,int]:
    """Emula borrow por segundo e largura dos campos do Flow Finalizer V5."""
    if last_ns >= first_ns:
        ds, dns = (last_s-first_s) & MAX48, last_ns-first_ns
    else:
        ds, dns = (last_s-first_s-1) & MAX48, 1_000_000_000+last_ns-first_ns
    return ds, dns


def exportar_pcap_ethernet(entrada: Path, destino: Path) -> None:
    """Grava o PCAP Ethernet II derivado, mantendo o arquivo oficial intacto."""
    if entrada.resolve() == destino.resolve():
        raise ValueError('Nunca sobrescrever o PCAP oficial')
    leitor = LeitorPcap(entrada)
    with destino.open('wb') as out:
        # Primeiro le para obter endianness, precisao e linktype.
        it = iter(leitor)
        try:
            prim = next(it)
        except StopIteration:
            prim = None
        if leitor.header is None:
            raise ValueError('Nao foi possivel ler o header')
        h = leitor.header
        out.write(h.magic)
        out.write(struct.pack(h.endian+'HHIIII', 2,4,0,0, max(262144,h.snaplen+10), DLT_EN10MB))
        registros = ([prim] if prim else [])
        # encadeamento que nao reabre a entrada, preserva todos os bytes
        import itertools
        for r in itertools.chain(registros,it):
            q, _ = normalizar_ethernet(r.bruto, h.linktype)
            novo_orig = r.orig_len + (10 if h.linktype == DLT_NULL else 0)
            out.write(struct.pack(h.endian+'IIII',r.sec,r.fracao,len(q),novo_orig))
            out.write(q)


def salvar_csv(path:Path, linhas:list[dict], nomes:list[str]):
    with path.open('w',newline='',encoding='utf-8-sig') as f:
        w=csv.DictWriter(f,fieldnames=nomes,extrasaction='ignore')
        w.writeheader();w.writerows(linhas)


def verificar_com_scapy(arquivo:Path) -> dict:
    """Confere a quantidade de registros com Scapy, opcional para ambientes sem a biblioteca."""
    try:
        from scapy.all import PcapReader, IP, IPv6, TCP, UDP
    except ImportError as e:
        raise RuntimeError('Scapy nao encontrada. Instale no Windows: py -m pip install scapy') from e
    cont = Counter()
    with PcapReader(str(arquivo)) as cap:
        for pkt in cap:
            cont['total'] += 1
            if IP in pkt:
                cont['ipv4']+=1
                if TCP in pkt: cont['tcp_ipv4']+=1
                if UDP in pkt: cont['udp_ipv4']+=1
            if IPv6 in pkt:
                cont['ipv6']+=1
    return dict(cont)


def executar(arquivo:Path, saida:Path, converter:bool=True,
             scapy:bool=False, tuser_arquivo:Path|None=None, leitor_modo:str='scapy')->dict:
    saida.mkdir(parents=True,exist_ok=True)
    sha = hashlib.sha256(arquivo.read_bytes()).hexdigest()
    leitor=LeitorPcap(arquivo)
    overrides={}
    if tuser_arquivo:
        raw=json.loads(tuser_arquivo.read_text(encoding='utf-8'))
        overrides={int(k):int(v) for k,v in raw.items()}
        if any(x not in (0,1) for x in overrides.values()):
            raise ValueError('TUSER de override deve ser 0 ou 1')
    tabela:dict[int,dict]={}
    por_chave=set()
    pacotes=[]
    classificados=Counter()
    motivos=Counter()
    avisos=Counter()
    if leitor_modo not in ('scapy','nativo'):
        raise ValueError('Leitor deve ser scapy ou nativo')
    registros = iterar_registros_scapy(arquivo) if leitor_modo == 'scapy' else iter(leitor)
    for r in registros:
        h = leitor.header
        if h is None:
            # RawPcapReader tem seu proprio cabecalho; a leitura exata aqui
            # recupera o DLT e a precisao do PCAP oficial.
            with arquivo.open('rb') as fh:
                global_header = fh.read(24)
            magic = global_header[:4]
            end = '<' if magic in (bytes.fromhex('d4c3b2a1'),bytes.fromhex('4d3cb2a1')) else '>'
            linktype = struct.unpack(end+'I',global_header[20:24])[0]
            h = PcapHeader(end, magic in (bytes.fromhex('4d3cb2a1'),bytes.fromhex('a1b23c4d')),
                           linktype,struct.unpack(end+'I',global_header[16:20])[0],magic)
            leitor.header = h
        assert h is not None
        quadro, modo = normalizar_ethernet(r.bruto,h.linktype)
        tuser=overrides.get(r.indice,1)
        meta, motivo = parse_como_parser(quadro) if tuser else (None,'tuser_zero')
        linha={
            'pacote': f'P{r.indice:05d}', 'indice':r.indice, 'tuser':tuser,
            'tamanho_capturado':r.incl_len,'timestamp_segundos':r.sec_tod,
            'timestamp_nanosegundos':r.ns_tod,'timestamp_tod_hex':r.tod_hex,
            'origem_enlace':modo,'status_parser':'ACEITO' if meta else 'DESCARTADO',
            'motivo':motivo if not meta else '',
            'status_fluxo':'NAO_APLICAVEL' if not meta else '',
            'src_ip':'','dst_ip':'','src_port':'','dst_port':'','protocol':'',
            'packet_length':'','flow_key_hex':'','hash_index':'','advertencia':'',
        }
        if meta is None:
            classificados['descartado_parser']+=1
            motivos[motivo]+=1
            pacotes.append(linha)
            continue
        linha.update(meta)
        classificados['aceito_parser']+=1
        if meta['advertencia']:
            avisos[meta['advertencia']]+=1
        por_chave.add(meta['flow_key_hex'])
        index=meta['hash_index']
        slot=tabela.get(index)
        if slot is None:
            tabela[index]={
                **meta,'index':index,
                'packet_count':1,'byte_count':meta['packet_length'],
                'first_sec':r.sec_tod,'first_ns':r.ns_tod,
                'last_sec':r.sec_tod,'last_ns':r.ns_tod,
                'first_packet':r.indice,'last_packet':r.indice,
            }
            classe='MISS'
        elif slot['flow_key_hex'] == meta['flow_key_hex']:
            slot['packet_count']=(slot['packet_count']+1)&MAX32
            slot['byte_count']=(slot['byte_count']+meta['packet_length'])&MAX32
            slot['last_sec']=r.sec_tod
            slot['last_ns']=r.ns_tod
            slot['last_packet']=r.indice
            classe='HIT'
        else:
            classe='COLLISION'
        classificados[classe]+=1
        linha['status_fluxo']=classe
        pacotes.append(linha)
    features=[]
    for index, slot in sorted(tabela.items()):
        ds,dns = diferenca_tod(slot['first_sec'],slot['first_ns'],slot['last_sec'],slot['last_ns'])
        if (slot['last_sec'],slot['last_ns']) < (slot['first_sec'],slot['first_ns']):
            avisos['timestamp_nao_monotonico_no_fluxo']+=1
        dur=(ds<<32)|dns
        key=int(slot['flow_key_hex'],16)
        vec=(key<<144) | (slot['packet_count']<<112) | (slot['byte_count']<<80) | dur
        features.append({
            'hash_index':index,'flow_key_hex':slot['flow_key_hex'],
            'src_ip':slot['src_ip'],'dst_ip':slot['dst_ip'],'src_port':slot['src_port'],
            'dst_port':slot['dst_port'],'protocol':slot['protocol'],
            'packet_count':slot['packet_count'],'byte_count':slot['byte_count'],
            'first_sec':slot['first_sec'],'first_ns':slot['first_ns'],
            'last_sec':slot['last_sec'],'last_ns':slot['last_ns'],
            'duration_seconds':ds,'duration_nanoseconds':dns,
            'duration_tod_hex':f'{dur:020x}',
            'feature_vector_hex':f'{vec:062x}',
            'first_packet':slot['first_packet'],'last_packet':slot['last_packet'],
        })
    summary={
        'arquivo_oficial':arquivo.name,'leitor_utilizado':leitor_modo,'sha256':sha,'git_blob_sha1':hashlib.sha1(b'blob '+str(arquivo.stat().st_size).encode()+b'\0'+arquivo.read_bytes()).hexdigest(),
        'linktype_original': leitor.header.linktype if leitor.header else None,
        'quantidade_pacotes':len(pacotes),
        'aceitos_no_parser':classificados['aceito_parser'],
        'descartados_no_parser':classificados['descartado_parser'],
        'chaves_distintas_de_pacotes_aceitos':len(por_chave),
        'miss':classificados['MISS'], 'hit':classificados['HIT'],
        'colisoes_crc16_descartadas':classificados['COLLISION'],
        'fluxos_armazenados':len(features),
        'vetores_esperados':len(features),
        'motivos_descartes':dict(motivos),'avisos_modelo':dict(avisos),
        'modelo':'funcional independente, nao equivale a simulacao HDL',
        'flow_key':'src_ip||dst_ip||src_port||dst_port||protocol (MSB primeiro)',
        'crc':'CRC16/CCITT-FALSE (0x1021, inicial 0xFFFF)',
        'byte_count':'soma de IPv4 Total Length com wrap 32 bits',
        'timestamp':'ToD: 48 bits segundos + 32 bits nanossegundos',
        'colisao':'descarta nova chave com CRC ocupado; nao substitui registro',
    }
    campos_p=['pacote','indice','tuser','status_parser','motivo','status_fluxo','src_ip','dst_ip',
              'src_port','dst_port','protocol','packet_length','flow_key_hex','hash_index',
              'timestamp_segundos','timestamp_nanosegundos','timestamp_tod_hex',
              'tamanho_capturado','origem_enlace','advertencia']
    campos_f=['hash_index','flow_key_hex','src_ip','dst_ip','src_port','dst_port','protocol',
              'packet_count','byte_count','first_sec','first_ns','last_sec','last_ns',
              'duration_seconds','duration_nanoseconds','duration_tod_hex','feature_vector_hex',
              'first_packet','last_packet']
    salvar_csv(saida/'resultado_por_pacote.csv',pacotes,campos_p)
    salvar_csv(saida/'features_esperadas.csv',features,campos_f)
    (saida/'feature_vectors_esperados.mem').write_text(
        '\n'.join(x['feature_vector_hex'] for x in features)+'\n',encoding='ascii')
    (saida/'resumo.json').write_text(json.dumps(summary,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
    (saida/'referencia_completa.json').write_text(json.dumps({
        'contrato':{k:summary[k] for k in ('flow_key','crc','byte_count','timestamp','colisao')},
        'resumo':summary,'pacotes':pacotes,'features':features},ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    (saida/'SHA256_PCAP_ORIGINAL.txt').write_text(f'{sha}  {arquivo.name}\n',encoding='ascii')
    if converter:
        exportar_pcap_ethernet(arquivo,saida/'teste_ethernet_para_vivado.pcap')
    if scapy:
        resumo_scapy=verificar_com_scapy(arquivo)
        (saida/'resumo_scapy.json').write_text(json.dumps(resumo_scapy,indent=2)+'\n',encoding='utf-8')
        summary['scapy']=resumo_scapy
        if resumo_scapy.get('total') != len(pacotes):
            raise AssertionError('Scapy e leitor PCAP discordam sobre a quantidade de registros')
    return summary


def main():
    raiz=Path(__file__).resolve().parent
    p=argparse.ArgumentParser(description='Modelo de referencia para PCAP oficial do TCC (nao executa o RTL).')
    p.add_argument('--pcap',type=Path,default=raiz/'entrada'/'teste.pcap')
    p.add_argument('--saida',type=Path,default=raiz/'saida')
    p.add_argument('--sem-ethernet',action='store_true',help='Nao gerar PCAP Ethernet II derivado')
    p.add_argument('--leitor',choices=['scapy','nativo'],default='scapy',help='Scapy por padrao; nativo e modo de contingencia')
    p.add_argument('--scapy-check',action='store_true',help='Conferir contagem por decodificacao Scapy (opcional)')
    p.add_argument('--tuser-json',type=Path,help='JSON {indice_do_registro: 0|1} (PCAP nao guarda TUSER)')
    args=p.parse_args()
    s=executar(args.pcap,args.saida,not args.sem_ethernet,args.scapy_check,args.tuser_json,args.leitor)
    print('PCAP oficial:',args.pcap)
    for k in ('quantidade_pacotes','aceitos_no_parser','descartados_no_parser','chaves_distintas_de_pacotes_aceitos',
              'miss','hit','colisoes_crc16_descartadas','fluxos_armazenados','vetores_esperados'):
        print(f'  {k}: {s[k]}')
    print('Saida:',args.saida)
    print('IMPORTANTE: referencia calculada em Python; nao significa PASS no Vivado/XSim.')


if __name__=='__main__':
    main()
