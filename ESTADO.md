# Estado

**Atualizado em 2026-12-17 (noite).**

## Onde parou

- **A prova principal funcionou no iPhone real** (teste de 17/12, 20:16 a 20:21, registro em `_local\artifacts\receptor.log`):
  - a conta grátis (Sideloadly) instalou o app com a extensão;
  - o iOS aceitou ativar a extensão e enviar para `http://192.168.1.10:8787`;
  - a extensão `EnvioFotos` foi acordada pelo iOS e entregou `IMG_0055.PNG` 5 s depois de a foto ser criada, com `origem: extensao`.
- **Defeito achado no teste e corrigido (falta provar no aparelho):** a mesma foto era reenviada a cada 4 a 5 s, sem parar.
  - Causa, pelo registro: em toda execução a extensão relatava `confirmados: 1` e `criados: 1`. Ela confirmava o job entregue, anotava a foto como enviada com a chave tirada de `job.resource` e, na mesma execução, não reconhecia essa chave ao varrer a biblioteca, então criava outro job. As duas chaves não batem. Qual parte difere (identificador ou tipo) ainda não foi medida.
  - Não era falha de entrega: `falhos: 0` e `repetidos: 0` em todos os ciclos. O receptor respondeu 201 e o iOS marcou o job como entregue.
  - Correção: a chave da foto viaja no destino do job (`&chave=`) e a foto entra na lista `pedidos` já na criação do job. Falha final espera 30 min antes de nova tentativa. Erro definitivo do servidor não é repetido.
  - A extensão agora relata `pedidos_guardados`, `chaves_diferentes` e `exemplo_chaves`, para o próximo teste medir a causa exata e se a lista sobrevive entre execuções.
- **Receptor:** não imprime mais traceback quando o iPhone fecha a conexão (`WinError 10054`). Vira uma linha: "O iPhone (IP) fechou a conexão (normal)", evento `conexao-fechada` no registro. A resposta do `/log` agora fecha a conexão. 10 testes passando (`python -I receptor\test_receptor.py -v`).
- **Compilação:** verde no GitHub Actions, execução 50182797200 (commit `3c2b814`). O novo `.ipa` (98 KB) está em `_local\artifacts\SyncPC.ipa`.

## Próximo passo

O dono **reinstala o novo `.ipa`** pelo Sideloadly (mesmo processo do [roteiro](docs/roteiro-de-teste.md), passo 4), reinicia o receptor, tira uma foto e traz o registro. Esperado: a foto chega **uma vez** e o receptor fica quieto. `IMG_0055.PNG` pode chegar mais uma ou duas vezes como `duplicado` (jobs deixados pela versão antiga) e depois parar.

## Ainda não provado no aparelho

1. Que o loop acabou com a correção.
2. Que a lista `pedidos` (`UserDefaults` da extensão) sobrevive entre execuções. Indício a favor: às 20:18:39 a extensão tinha o endereço guardado sem nenhum job na fila.
3. Envio com o app fechado há muito tempo e com o iPhone bloqueado (o teste foi feito poucos segundos depois de usar o app).
4. Funcionamento com o iCloud Fotos ligado e com vídeo grande.
5. O que acontece com o notebook desligado (falha, repetição e espera de 30 min).

## Problemas conhecidos no código (não corrigidos)

- A extensão manda duas linhas de registro por execução e espera até 5 s por cada uma. Com o notebook desligado, isso segura a extensão por até 10 s. Serve para a prova; sai antes da App Store.
- Job com erro definitivo só é confirmado se aparecer na lista `.acknowledge` do iOS. Não foi verificado se um job falho aparece nas duas listas (`.retry` e `.acknowledge`).
- A lista `pedidos` guarda no máximo 20.000 chaves; passando disso, as mais antigas poderiam ser reenviadas.
- Só o original é enviado; a versão editada da foto não vai.
- O receptor aceita envio de qualquer aparelho da rede, sem senha e sem criptografia (HTTP).
- O receptor lê o arquivo inteiro na memória para comparar duplicado; pesa com vídeo grande.
- Para a App Store: `NSAllowsArbitraryLoads` liberado, `BackgroundUploadURLBase` apontando para `apple.com`, e a API usada (`PHBackgroundResourceUploadExtension`, `job.resource`) está marcada como obsoleta no iOS 27.
- Aviso na compilação: o app só declara a orientação retrato.

## Pendência fora deste repositório

Registrar na pesquisa da Central de Inteligência (`2026-12-17-app-sync-iphone-windows-viabilidade.md`) que as premissas 1 e 2 (instalação com conta grátis e envio pela extensão para IP da rede local) foram confirmadas no aparelho.
