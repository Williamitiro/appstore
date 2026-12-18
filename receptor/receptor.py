"""Receptor do notebook para a prova de sincronização iPhone <-> PC.

Recebe as fotos que o iPhone envia (pelo app ou pela extensão de envio em
segundo plano do iOS), grava numa pasta e anota tudo num registro, para
sabermos quando o iOS disparou o envio e o que chegou.

Também mostra uma pasta do notebook ao iPhone (só leitura): a extensão de
arquivos do app lista e baixa o que estiver nela, e ela aparece no app
Arquivos do iPhone.

Só usa a biblioteca padrão do Python 3.10+. Uso:

    python receptor\\receptor.py
    python receptor\\receptor.py --porta 8787 --pasta D:\\Fotos --compartilhar D:\\ParaOiPhone
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import socket
import sys
import threading
import traceback
import urllib.parse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

VERSAO = "0.2.0"
RAIZ_REPO = Path(__file__).resolve().parent.parent
PASTA_PADRAO = RAIZ_REPO / "_local" / "backups" / "fotos-recebidas"
COMPARTILHADA_PADRAO = RAIZ_REPO / "_local" / "backups" / "para-o-iphone"
REGISTRO_PADRAO = RAIZ_REPO / "_local" / "artifacts" / "receptor.log"
BLOCO = 1024 * 1024
LIMITE_LOG = 64 * 1024


def agora() -> str:
    return dt.datetime.now().astimezone().isoformat(timespec="seconds")


def nome_seguro(nome: str) -> str:
    """Tira caminhos e caracteres proibidos no Windows; nunca devolve vazio."""
    nome = nome.replace("\\", "/").split("/")[-1]
    nome = re.sub(r'[<>:"|?*\x00-\x1f]', "_", nome).strip(" .")
    if not nome or nome in {".", ".."}:
        nome = "sem-nome"
    raiz, ext = os.path.splitext(nome)
    return raiz[:120] + ext[:16]


def subpasta_por_data(criada: str | None) -> str:
    """AAAA/MM pela data da foto (cabeçalho X-Criada); sem data, usa hoje."""
    data = None
    if criada:
        try:
            data = dt.datetime.fromisoformat(criada.replace("Z", "+00:00"))
        except ValueError:
            data = None
    data = data or dt.datetime.now()
    return f"{data.year:04d}/{data.month:02d}"


class Registro:
    """Uma linha JSON por evento, em arquivo, e um resumo legível na tela."""

    def __init__(self, caminho: Path, silencioso: bool = False):
        self.caminho = caminho
        self.silencioso = silencioso
        self.trava = threading.Lock()
        caminho.parent.mkdir(parents=True, exist_ok=True)

    def anotar(self, evento: str, resumo: str, **dados) -> None:
        linha = {"hora": agora(), "evento": evento, **dados}
        with self.trava:
            with self.caminho.open("a", encoding="utf-8") as f:
                f.write(json.dumps(linha, ensure_ascii=False) + "\n")
        if not self.silencioso:
            print(f"[{linha['hora'][11:19]}] {resumo}", flush=True)


class Receptor(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = f"ReceptorSync/{VERSAO}"

    # Preenchidos por criar_servidor().
    pasta: Path
    compartilhada: Path
    registro: Registro

    # --- utilidades -------------------------------------------------------

    def log_message(self, format, *args):  # noqa: A002 - assinatura da base
        pass  # o registro próprio já anota tudo

    def _cabecalhos(self) -> dict[str, str]:
        return {k: v for k, v in self.headers.items()}

    def _responder(self, status: int, corpo: dict | None = None, extras: dict | None = None):
        dados = b"" if corpo is None else json.dumps(corpo, ensure_ascii=False).encode()
        self.send_response(status)
        for k, v in (extras or {}).items():
            self.send_header(k, v)
        if corpo is not None:
            self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(dados)))
        self.end_headers()
        if dados and self.command != "HEAD":
            self.wfile.write(dados)

    def _ler_corpo(self, destino) -> int:
        """Copia o corpo para `destino` (aceita Content-Length ou chunked)."""
        total = 0
        if "chunked" in self.headers.get("Transfer-Encoding", "").lower():
            while True:
                linha = self.rfile.readline(1024).strip()
                tamanho = int(linha.split(b";")[0], 16)
                if tamanho == 0:
                    while self.rfile.readline(1024).strip():
                        pass  # descarta trailers
                    return total
                restante = tamanho
                while restante:
                    pedaco = self.rfile.read(min(BLOCO, restante))
                    if not pedaco:
                        raise ConnectionError("conexão caiu no meio do envio")
                    destino.write(pedaco)
                    restante -= len(pedaco)
                    total += len(pedaco)
                self.rfile.readline(1024)  # CRLF depois de cada bloco
        tamanho = self.headers.get("Content-Length")
        if tamanho is None:
            raise ValueError("sem Content-Length nem chunked")
        restante = int(tamanho)
        while restante:
            pedaco = self.rfile.read(min(BLOCO, restante))
            if not pedaco:
                raise ConnectionError("conexão caiu no meio do envio")
            destino.write(pedaco)
            restante -= len(pedaco)
            total += len(pedaco)
        return total

    # --- rotas ------------------------------------------------------------

    def do_GET(self):
        rota = self.path.split("?")[0]
        if rota.startswith("/pasta/"):
            self._pasta(rota)
            return
        if rota == "/saude":
            self.registro.anotar(
                "saude", f"Teste de conexão de {self.client_address[0]}",
                ip=self.client_address[0], cabecalhos=self._cabecalhos(),
            )
            self._responder(200, {"ok": True, "nome": socket.gethostname(), "versao": VERSAO})
            return
        self._responder(404, {"ok": False, "erro": "rota inexistente"})

    # --- pasta compartilhada (PC -> iPhone, só leitura) --------------------

    def _caminho_pedido(self) -> tuple[str, Path] | None:
        """Lê ?caminho= e garante que ele fica dentro da pasta compartilhada."""
        consulta = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
        relativo = (consulta.get("caminho") or [""])[0].replace("\\", "/").strip("/")
        raiz = self.compartilhada.resolve()
        alvo = (raiz / relativo).resolve() if relativo else raiz
        if alvo != raiz and raiz not in alvo.parents:
            return None
        if any(parte.startswith(".") for parte in Path(relativo).parts):
            return None
        return relativo, alvo

    def _descrever(self, caminho: Path) -> dict:
        info = caminho.stat()
        return {
            "nome": caminho.name,
            "caminho": caminho.relative_to(self.compartilhada.resolve()).as_posix(),
            "pasta": caminho.is_dir(),
            "tamanho": 0 if caminho.is_dir() else info.st_size,
            "modificado": round(info.st_mtime, 3),
        }

    def _pasta(self, rota: str):
        pedido = self._caminho_pedido()
        if pedido is None:
            self._responder(403, {"ok": False, "erro": "caminho fora da pasta compartilhada"})
            return
        relativo, alvo = pedido
        if not alvo.exists():
            self._responder(404, {"ok": False, "erro": "não existe"})
            return
        if rota == "/pasta/lista":
            if not alvo.is_dir():
                self._responder(400, {"ok": False, "erro": "não é pasta"})
                return
            itens = [
                self._descrever(filho) for filho in sorted(alvo.iterdir(), key=lambda c: c.name.lower())
                if not filho.name.startswith(".") and (filho.is_dir() or filho.is_file())
            ]
            self.registro.anotar(
                "pasta-lista", f"iPhone listou a pasta /{relativo} ({len(itens)} itens)",
                ip=self.client_address[0], caminho=relativo, itens=len(itens),
            )
            self._responder(200, {"ok": True, "itens": itens})
        elif rota == "/pasta/item":
            self._responder(200, {"ok": True, "item": self._descrever(alvo)})
        elif rota == "/pasta/arquivo":
            if not alvo.is_file():
                self._responder(400, {"ok": False, "erro": "não é arquivo"})
                return
            tamanho = alvo.stat().st_size
            inicio = dt.datetime.now()
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(tamanho))
            self.end_headers()
            with alvo.open("rb") as f:
                while pedaco := f.read(BLOCO):
                    self.wfile.write(pedaco)
            segundos = (dt.datetime.now() - inicio).total_seconds()
            self.registro.anotar(
                "pasta-arquivo", f"iPhone baixou /{relativo} ({tamanho/1e6:.2f} MB, {segundos:.1f} s)",
                ip=self.client_address[0], caminho=relativo, bytes=tamanho, segundos=round(segundos, 2),
            )
        else:
            self._responder(404, {"ok": False, "erro": "rota inexistente"})

    def do_OPTIONS(self):
        # O iOS pergunta se o servidor aceita envio retomável. Não aceitamos:
        # a documentação da Apple manda responder 501 nesse caso.
        self.registro.anotar(
            "options", f"iOS perguntou sobre envio retomável ({self.path})",
            ip=self.client_address[0], caminho=self.path, cabecalhos=self._cabecalhos(),
        )
        self._responder(501)

    def do_PUT(self):
        self.do_POST()

    def do_POST(self):
        rota = self.path.split("?")[0]
        if rota == "/envio":
            self._receber_arquivo()
        elif rota == "/log":
            self._receber_log()
        else:
            self._responder(404, {"ok": False, "erro": "rota inexistente"})

    def _receber_log(self):
        tamanho = int(self.headers.get("Content-Length") or 0)
        if tamanho > LIMITE_LOG:
            self._responder(413, {"ok": False, "erro": "log grande demais"})
            return
        bruto = self.rfile.read(tamanho) if tamanho else b""
        try:
            dados = json.loads(bruto or b"{}")
        except json.JSONDecodeError:
            dados = {"texto": bruto.decode("utf-8", "replace")}
        origem = dados.get("origem", "?") if isinstance(dados, dict) else "?"
        texto = dados.get("evento", "") if isinstance(dados, dict) else ""
        self.registro.anotar("log-iphone", f"iPhone ({origem}): {texto}", ip=self.client_address[0], dados=dados)
        # Fecha a conexão depois de cada linha de registro: a extensão do iPhone
        # é encerrada logo em seguida e derrubaria uma conexão deixada aberta.
        self.close_connection = True
        self._responder(200, {"ok": True}, {"Connection": "close"})

    def _receber_arquivo(self):
        h = self.headers
        nome = nome_seguro(urllib.parse.unquote(h.get("X-Nome-Arquivo", "") or "sem-nome"))
        subpasta = self.pasta / subpasta_por_data(h.get("X-Criada"))
        subpasta.mkdir(parents=True, exist_ok=True)
        parcial = subpasta / f".{nome}.{threading.get_ident()}.parcial"
        inicio = dt.datetime.now()
        soma = hashlib.sha256()

        class ComSoma:
            def __init__(self, f):
                self.f = f

            def write(self, b):
                soma.update(b)
                self.f.write(b)

        try:
            with parcial.open("wb") as f:
                total = self._ler_corpo(ComSoma(f))
        except ValueError as erro:
            parcial.unlink(missing_ok=True)
            self.registro.anotar("erro", f"Envio recusado: {erro}", erro=str(erro), cabecalhos=self._cabecalhos())
            self.close_connection = True
            self._responder(411, {"ok": False, "erro": str(erro)})
            return
        except (ConnectionError, OSError) as erro:
            parcial.unlink(missing_ok=True)
            self.registro.anotar("erro", f"Envio interrompido: {erro}", erro=str(erro), cabecalhos=self._cabecalhos())
            self.close_connection = True
            return

        sha = soma.hexdigest()
        destino = subpasta / nome
        situacao = "novo"
        if destino.exists():
            if hashlib.sha256(destino.read_bytes()).hexdigest() == sha:
                situacao = "duplicado"
            else:
                raiz, ext = os.path.splitext(nome)
                n = 2
                while (subpasta / f"{raiz} ({n}){ext}").exists():
                    n += 1
                destino = subpasta / f"{raiz} ({n}){ext}"
                situacao = "nome-repetido"
        if situacao == "duplicado":
            parcial.unlink(missing_ok=True)
        else:
            os.replace(parcial, destino)

        segundos = (dt.datetime.now() - inicio).total_seconds()
        origem = h.get("X-Origem", "?")
        relativo = destino.relative_to(self.pasta).as_posix()
        self.registro.anotar(
            "arquivo",
            f"Recebido {relativo} ({total/1e6:.2f} MB, {segundos:.1f} s, origem: {origem}, {situacao})",
            ip=self.client_address[0], arquivo=relativo, bytes=total, sha256=sha,
            segundos=round(segundos, 2), origem=origem, situacao=situacao,
            metodo=self.command, cabecalhos=self._cabecalhos(),
        )
        self._responder(
            201,
            {"ok": True, "arquivo": relativo, "bytes": total, "sha256": sha, "situacao": situacao},
            {"X-Sha256": sha},
        )


class Servidor(ThreadingHTTPServer):
    """Não despeja traceback na tela quando o iPhone fecha a conexão."""

    registro: Registro

    def handle_error(self, request, client_address):
        erro = sys.exc_info()[1]
        ip = client_address[0] if client_address else "?"
        if isinstance(erro, (ConnectionError, TimeoutError)):
            # Normal: o iOS encerra a extensão e a conexão ociosa cai junto
            # (no Windows, WinError 10054). Nenhum arquivo se perde por isso.
            self.registro.anotar(
                "conexao-fechada", f"O iPhone ({ip}) fechou a conexão (normal)",
                ip=ip, erro=type(erro).__name__,
            )
            return
        self.registro.anotar(
            "erro", f"Erro inesperado ao atender {ip}: {type(erro).__name__}: {erro}",
            ip=ip, erro=f"{type(erro).__name__}: {erro}", detalhe=traceback.format_exc(),
        )


def criar_servidor(porta: int, pasta: Path, registro: Registro, endereco: str = "0.0.0.0",
                   compartilhada: Path | None = None) -> ThreadingHTTPServer:
    pasta.mkdir(parents=True, exist_ok=True)
    compartilhada = compartilhada or pasta.parent / "para-o-iphone"
    compartilhada.mkdir(parents=True, exist_ok=True)
    classe = type("ReceptorConfigurado", (Receptor,),
                  {"pasta": pasta, "compartilhada": compartilhada, "registro": registro})
    servidor = Servidor((endereco, porta), classe)
    servidor.registro = registro
    servidor.daemon_threads = True
    return servidor


def ips_locais() -> list[str]:
    ips = set()
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ips.add(info[4][0])
    except socket.gaierror:
        pass
    try:  # descobre o IP da saída padrão sem enviar nada
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 9))
            ips.add(s.getsockname()[0])
    except OSError:
        pass
    return sorted(ip for ip in ips if not ip.startswith("127."))


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description="Receptor de fotos do iPhone (prova técnica).")
    p.add_argument("--porta", type=int, default=8787)
    p.add_argument("--pasta", type=Path, default=PASTA_PADRAO, help="onde gravar as fotos")
    p.add_argument("--compartilhar", type=Path, default=COMPARTILHADA_PADRAO,
                   help="pasta do notebook que aparece no app Arquivos do iPhone (só leitura)")
    p.add_argument("--registro", type=Path, default=REGISTRO_PADRAO, help="arquivo de registro (JSON por linha)")
    a = p.parse_args(argv)
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    registro = Registro(a.registro)
    servidor = criar_servidor(a.porta, a.pasta, registro, compartilhada=a.compartilhar)
    print(f"Receptor {VERSAO} ligado na porta {a.porta}.")
    print(f"Fotos em:    {a.pasta}")
    print(f"Para o iPhone (aparece no app Arquivos): {a.compartilhar}")
    print(f"Registro em: {a.registro}")
    ips = ips_locais()
    if ips:
        print("No app do iPhone, digite um destes endereços (o da rede Wi-Fi de casa):")
        for ip in ips:
            print(f"    {ip}:{a.porta}")
    print("Deixe esta janela aberta. Ctrl+C para desligar.\n")
    registro.anotar("ligado", "Receptor ligado", porta=a.porta, pasta=str(a.pasta), ips=ips)
    try:
        servidor.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        servidor.server_close()
        registro.anotar("desligado", "Receptor desligado")
    return 0


if __name__ == "__main__":
    sys.exit(main())
