"""Testes do receptor: sobe o servidor numa porta livre e simula o iPhone."""

import contextlib
import hashlib
import http.client
import io
import json
import shutil
import socket
import struct
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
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

    def test_log_fecha_a_conexao(self):
        r, _ = self.pedir("POST", "/log", b"{}", {"Content-Type": "application/json"})
        self.assertEqual(r.getheader("Connection"), "close")

    def esperar_evento(self, nome, segundos=5.0):
        fim = time.monotonic() + segundos
        while time.monotonic() < fim:
            achados = [e for e in self.eventos() if e["evento"] == nome]
            if achados:
                return achados
            time.sleep(0.05)
        return []

    def test_conexao_resetada_nao_gera_traceback(self):
        """O iPhone derruba a conexão (RST, WinError 10054): uma linha curta, sem traceback."""
        erros = io.StringIO()
        with contextlib.redirect_stderr(erros):
            s = socket.create_connection(("127.0.0.1", self.porta), timeout=5)
            s.sendall(b"GET /saude HTTP/1.1\r\nHost: x\r\n\r\n")
            self.assertIn(b"200", s.recv(4096))
            # Fecha com RST enquanto o servidor espera o próximo pedido.
            s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("hh", 1, 0))
            s.close()
            achados = self.esperar_evento("conexao-fechada")
        self.assertEqual(len(achados), 1, "o reset deveria virar uma linha no registro")
        self.assertEqual(achados[0]["erro"], "ConnectionResetError")
        self.assertNotIn("Traceback", erros.getvalue())
        r, _ = self.pedir("GET", "/saude")  # o receptor continua atendendo
        self.assertEqual(r.status, 200)

    def test_erro_inesperado_vira_uma_linha_com_detalhe(self):
        erros = io.StringIO()
        with contextlib.redirect_stderr(erros):
            try:
                raise RuntimeError("defeito de teste")
            except RuntimeError:
                self.servidor.handle_error(None, ("10.0.0.9", 1234))
        ultimo = self.eventos()[-1]
        self.assertEqual(ultimo["evento"], "erro")
        self.assertIn("defeito de teste", ultimo["erro"])
        self.assertIn("Traceback", ultimo["detalhe"])
        self.assertEqual(erros.getvalue(), "")


    # --- pasta compartilhada (PC -> iPhone) ---------------------------------

    def preparar_pasta(self):
        raiz = self.tmp / "para-o-iphone"
        (raiz / "Documentos").mkdir(parents=True)
        (raiz / "Documentos" / "contrato.pdf").write_bytes(b"%PDF-1.7 teste")
        (raiz / "ação.txt").write_text("olá", encoding="utf-8")
        (raiz / ".oculto").write_text("x", encoding="utf-8")
        return raiz

    def test_pasta_lista_raiz_e_subpasta(self):
        self.preparar_pasta()
        r, dados = self.pedir("GET", "/pasta/lista")
        self.assertEqual(r.status, 200)
        itens = json.loads(dados)["itens"]
        self.assertEqual([i["nome"] for i in itens], ["ação.txt", "Documentos"])
        self.assertTrue(itens[1]["pasta"])
        r, dados = self.pedir("GET", "/pasta/lista?caminho=Documentos")
        item = json.loads(dados)["itens"][0]
        self.assertEqual(item["caminho"], "Documentos/contrato.pdf")
        self.assertEqual(item["tamanho"], len(b"%PDF-1.7 teste"))

    def test_pasta_baixa_arquivo_e_item(self):
        self.preparar_pasta()
        r, dados = self.pedir("GET", "/pasta/arquivo?caminho=Documentos/contrato.pdf")
        self.assertEqual(r.status, 200)
        self.assertEqual(dados, b"%PDF-1.7 teste")
        r, dados = self.pedir("GET", "/pasta/item?caminho=" + urllib.parse.quote("ação.txt"))
        self.assertEqual(json.loads(dados)["item"]["nome"], "ação.txt")
        self.assertIn("pasta-arquivo", [e["evento"] for e in self.eventos()])

    def test_pasta_recusa_sair_da_raiz_e_oculto(self):
        self.preparar_pasta()
        (self.tmp / "segredo.txt").write_text("não", encoding="utf-8")
        for caminho in ("../segredo.txt", "..%2Fsegredo.txt", ".oculto", "Documentos/../../segredo.txt"):
            r, _ = self.pedir("GET", "/pasta/arquivo?caminho=" + caminho)
            self.assertIn(r.status, (403, 404), caminho)
        r, _ = self.pedir("GET", "/pasta/arquivo?caminho=nao-existe.pdf")
        self.assertEqual(r.status, 404)


if __name__ == "__main__":
    unittest.main()
