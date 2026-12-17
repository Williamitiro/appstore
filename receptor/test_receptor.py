"""Testes do receptor: sobe o servidor numa porta livre e simula o iPhone."""

import hashlib
import http.client
import json
import shutil
import sys
import tempfile
import threading
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import receptor  # noqa: E402


class TesteReceptor(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="rcp-"))
        self.registro = receptor.Registro(self.tmp / "registro.log", silencioso=True)
        self.servidor = receptor.criar_servidor(0, self.tmp / "fotos", self.registro, "127.0.0.1")
        self.porta = self.servidor.server_address[1]
        threading.Thread(target=self.servidor.serve_forever, daemon=True).start()

    def tearDown(self):
        self.servidor.shutdown()
        self.servidor.server_close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def pedir(self, metodo, caminho, corpo=None, cabecalhos=None, chunked=False):
        c = http.client.HTTPConnection("127.0.0.1", self.porta, timeout=10)
        c.request(metodo, caminho, body=corpo, headers=cabecalhos or {}, encode_chunked=chunked)
        r = c.getresponse()
        dados = r.read()
        c.close()
        return r, dados

    def eventos(self):
        linhas = (self.tmp / "registro.log").read_text(encoding="utf-8").splitlines()
        return [json.loads(x) for x in linhas]

    def test_saude(self):
        r, dados = self.pedir("GET", "/saude")
        self.assertEqual(r.status, 200)
        self.assertTrue(json.loads(dados)["ok"])

    def test_options_responde_501(self):
        r, _ = self.pedir("OPTIONS", "/envio")
        self.assertEqual(r.status, 501)
        self.assertEqual(self.eventos()[-1]["evento"], "options")

    def test_envio_grava_por_data_e_confere_hash(self):
        corpo = b"\xff\xd8foto-de-teste" * 1000
        r, dados = self.pedir("POST", "/envio", corpo, {
            "X-Nome-Arquivo": "IMG_0001.HEIC",
            "X-Criada": "2026-12-17T10:00:00-03:00",
            "X-Origem": "extensao",
        })
        self.assertEqual(r.status, 201)
        resp = json.loads(dados)
        self.assertEqual(resp["sha256"], hashlib.sha256(corpo).hexdigest())
        self.assertEqual(r.getheader("X-Sha256"), resp["sha256"])
        gravado = self.tmp / "fotos" / "2026" / "12" / "IMG_0001.HEIC"
        self.assertEqual(gravado.read_bytes(), corpo)
        self.assertEqual(self.eventos()[-1]["origem"], "extensao")

    def test_envio_chunked(self):
        corpo = b"video" * 50000
        r, dados = self.pedir("PUT", "/envio", iter([corpo[:1000], corpo[1000:]]),
                              {"X-Nome-Arquivo": "IMG_0002.MOV"}, chunked=True)
        self.assertEqual(r.status, 201)
        self.assertEqual(json.loads(dados)["bytes"], len(corpo))

    def test_duplicado_e_nome_repetido(self):
        cab = {"X-Nome-Arquivo": "a.jpg", "X-Criada": "2026-01-02T00:00:00Z"}
        self.pedir("POST", "/envio", b"um", cab)
        _, d2 = self.pedir("POST", "/envio", b"um", cab)
        self.assertEqual(json.loads(d2)["situacao"], "duplicado")
        _, d3 = self.pedir("POST", "/envio", b"dois", cab)
        self.assertEqual(json.loads(d3)["arquivo"], "2026/01/a (2).jpg")

    def test_nome_com_caminho_e_acentos(self):
        _, d = self.pedir("POST", "/envio", b"x", {"X-Nome-Arquivo": "..%2F..%2Fsegredo%3A%C3%A9.jpg"})
        arquivo = json.loads(d)["arquivo"]
        self.assertTrue(arquivo.endswith("/segredo_é.jpg"), arquivo)
        self.assertFalse((self.tmp / "segredo_é.jpg").exists())

    def test_log_do_iphone(self):
        r, _ = self.pedir("POST", "/log", json.dumps({"origem": "extensao", "evento": "process"}).encode(),
                          {"Content-Type": "application/json"})
        self.assertEqual(r.status, 200)
        self.assertEqual(self.eventos()[-1]["dados"]["evento"], "process")


if __name__ == "__main__":
    unittest.main()
