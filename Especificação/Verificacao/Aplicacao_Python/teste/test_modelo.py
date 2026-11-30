import sys
from pathlib import Path
import unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from modelo_referencia_pcap import crc16_ccitt_false, diferenca_tod, normalizar_ethernet,parse_como_parser,DLT_NULL
from comparar_com_hdl import comparar

class TesteModelo(unittest.TestCase):
    def test_crc_padrao(self):
        self.assertEqual(crc16_ccitt_false(b'123456789'),0x29b1)
    def test_colisao_dirigida(self):
        a=bytes.fromhex('0a011a89c000020108c801bb06')
        b=bytes.fromhex('0a013bb4c000020155f401bb06')
        self.assertNotEqual(a,b)
        self.assertEqual(crc16_ccitt_false(a),crc16_ccitt_false(b))
        self.assertEqual(crc16_ccitt_false(a),0x58bc)
    def test_tod_borrow(self):
        self.assertEqual(diferenca_tod(10,900_000_000,11,100_000_000),(0,200_000_000))
    def test_tod_mais_um_segundo(self):
        self.assertEqual(diferenca_tod(10,100_000_000,11,300_000_000),(1,200_000_000))
    def test_normalizar_dlt_null(self):
        ethernet,_=normalizar_ethernet(b'\x02\x00\x00\x00'+bytes.fromhex('45000028000000004006')+b'\0'*30,DLT_NULL)
        self.assertEqual(ethernet[12:14],b'\x08\x00')
    def test_rejeitar_ether_ipv6(self):
        self.assertEqual(parse_como_parser(b'\0'*12+b'\x86\xdd'+b'\0'*70)[0],None)
    def test_modelo_pcap_real_basico(self):
        import json
        from modelo_referencia_pcap import executar
        from tempfile import TemporaryDirectory
        raiz=Path(__file__).resolve().parents[1]
        with TemporaryDirectory() as d:
            r=executar(raiz/'entrada'/'teste.pcap',Path(d),converter=False,leitor_modo='nativo')
            self.assertEqual(r['quantidade_pacotes'],10374)
            self.assertEqual(r['aceitos_no_parser'],7904)
            self.assertEqual(r['colisoes_crc16_descartadas'],23)
            self.assertEqual(r['vetores_esperados'],1099)
    def test_comparacao_mem(self):
        self.assertFalse(comparar(['0'*62],['0'*62]))
        self.assertTrue(comparar(['0'*62],['1'.zfill(62)]))

if __name__=='__main__':unittest.main()
