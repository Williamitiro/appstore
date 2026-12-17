# Estado

**Atualizado em 2026-12-17.**

## Onde parou

- Prova técnica montada: receptor no Windows, app mínimo e extensão de envio em segundo plano, e compilação grátis no GitHub Actions.
- O receptor passou nos 7 testes locais e num teste real por HTTP no notebook.
- O app do iPhone não foi testado no aparelho.

## Próximo passo

O dono segue o [roteiro de teste](docs/roteiro-de-teste.md) no iPhone e traz o registro do receptor.

## Perguntas abertas, só respondidas no aparelho

1. A conta grátis (Sideloadly/Impactor) instala o app com a extensão ExtensionKit?
2. O iOS aceita ativar a extensão e envia para `http://192.168.x.x`?
3. O iOS envia sozinho, com o app fechado? Em quanto tempo?
4. Funciona com o iCloud Fotos ligado?
