# Sync iPhone ↔ PC (prova técnica)

O objetivo é um app grátis que mantenha o iPhone sincronizado sozinho com um notebook Windows, sem Mac, sem nuvem paga e sem servidor.

Este repositório é a **prova técnica**: o mínimo necessário para descobrir, num iPhone real, se o iOS envia fotos novas para o notebook com o app fechado.

A pesquisa que justifica o projeto está na Central de Inteligência: `pesquisas/2026-12-17-app-sync-iphone-windows-viabilidade.md`.

## O que tem aqui

| Pasta | O que é |
|---|---|
| `receptor/` | Programa do notebook (Python, só biblioteca padrão). Recebe as fotos, grava em `_local\backups\fotos-recebidas\AAAA\MM\` e anota tudo em `_local\artifacts\receptor.log`. |
| `ios/App/` | App mínimo do iPhone (SwiftUI): endereço do notebook, permissões, ativar o envio e ver a fila do iOS. |
| `ios/Extensao/` | Extensão que o iOS acorda em segundo plano para enviar fotos novas (API `PHBackgroundResourceUploadExtension`; o app exige iOS 26.5+). |
| `ios/Compartilhado/` | Código usado pelo app e pela extensão. |
| `ios/project.yml` | Definição do projeto. O XcodeGen gera o `.xcodeproj` na nuvem. |
| `.github/workflows/ios.yml` | Compila o app numa máquina macOS grátis do GitHub, sem assinatura, e gera o `SyncPC.ipa`. |
| `docs/roteiro-de-teste.md` | Passo a passo da prova. |

## Como funciona

1. O app grava o endereço do notebook e cria o primeiro "job" de envio. O endereço e a data de corte vão dentro da URL desse job.
2. O iOS acorda a extensão quando quer. Ela lê o endereço pelos jobs, confirma o que já foi enviado e coloca as fotos novas na fila.
3. Quem envia é o próprio iOS, mesmo com o app fechado e a tela bloqueada. Ele faz um POST com o arquivo cru para `http://IP:8787/envio`.
4. O receptor grava o arquivo e devolve o SHA-256. A extensão também manda linhas de registro para `/log`, para sabermos quando o iOS a acordou.

**Escolhas para reduzir o risco da instalação grátis:**
- sem App Group;
- sem entitlements;
- sem push;
- sem iCloud.

## Testes do receptor

```powershell
python receptor\test_receptor.py -v
```

## Limites conhecidos

- Quem decide quando a extensão roda é o iOS. Sem Mac não existe o "modo de teste" que força o envio na hora.
- A instalação com Apple ID grátis vale 7 dias.
- Não sabemos se a conta grátis aceita esse tipo de extensão (ExtensionKit). A prova responde isso.
- A segurança é a mínima de uma prova: HTTP sem senha na rede local. Antes de qualquer publicação é preciso pareamento e chave.
