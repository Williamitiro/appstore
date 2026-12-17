# Estado

**Atualizado em 2026-12-17.**

## Onde parou

- **Receptor do Windows:** passou nos 7 testes locais e num teste real por HTTP no notebook.
- **App e extensão do iPhone:** **compilados com sucesso** no GitHub Actions (repositório `Williamitiro/appstore`, execução 50128256273).
  - A extensão está em `SyncPC.app/Extensions/EnvioFotos.appex`, com o ponto `com.apple.photos.background-upload`.
  - O `.ipa`, sem assinatura (90 KB), foi baixado em `_local\artifacts\SyncPC.ipa`.
- **iOS mínimo: 26.5.** Na primeira compilação, `fetchJobs(action: .process)` exigiu 26.5 e `creationRequestForJob` exigiu 26.4.
- Nada foi testado no iPhone ainda.

## Próximo passo

O dono segue o [roteiro de teste](docs/roteiro-de-teste.md) a partir do passo 1 e traz o registro do receptor (`_local\artifacts\receptor.log`). O `.ipa` já está baixado, então o passo 2 pode ser pulado.

## Perguntas abertas, só respondidas no aparelho

1. A conta grátis (Sideloadly/Impactor) instala o app com a extensão ExtensionKit?
2. O iOS aceita ativar a extensão e envia para `http://192.168.x.x`?
3. O iOS envia sozinho, com o app fechado? Em quanto tempo?
4. Funciona com o iCloud Fotos ligado?
