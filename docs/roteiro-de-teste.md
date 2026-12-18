# Como testar o app no seu iPhone (passo a passo, sem gastar nada)

## Primeiro, o que é cada coisa

- **O que estamos testando:** se o iPhone manda as fotos novas para o notebook **sozinho**, com o app fechado, pelo Wi-Fi de casa. Se funcionar, a ideia do app para a App Store se prova.
- **Receptor:** um programinha que roda no notebook e recebe as fotos. É a janela preta que você já abriu e que mostra "Receptor ligado". Ele guarda as fotos em `C:\dev\sync-iphone-pc\_local\backups\fotos-recebidas`.
- **SyncPC.ipa:** é o **instalador do app de iPhone**, como um `.exe` é o instalador de um programa no Windows. Eu já o gerei e ele está no notebook, em `C:\dev\sync-iphone-pc\_local\artifacts\SyncPC.ipa`.
- **Por que não instalar pela App Store:** o app ainda não está lá. Para publicar, a Apple cobra US$ 99 por ano. Para testar no seu próprio iPhone, a Apple deixa instalar de graça usando o seu Apple ID normal. O app instalado assim funciona por 7 dias; depois é só instalar de novo.
- **Sideloadly:** programa grátis para Windows que pega o `.ipa`, assina com o seu Apple ID e instala no iPhone pelo cabo. Ele faz a parte que um Mac faria. Site: sideloadly.io.
- **Impactor:** outro programa que faz a mesma coisa, de código aberto. Só use se o Sideloadly der erro.

## Antes de começar

1. **Versão do iPhone.** Ajustes > Geral > Sobre > Versão do iOS. Precisa ser **26.5 ou mais nova**. Se não for, atualize em Ajustes > Geral > Atualização de Software.
2. **Mesmo Wi-Fi.** O iPhone e o notebook precisam estar na mesma rede de casa.
3. **Cabo** para ligar o iPhone no notebook.

## Passo 1: deixar o receptor ligado (já feito)

A janela que você abriu é o receptor. **Deixe-a aberta** durante todo o teste.

Ela mostrou estes endereços:

```
100.111.53.41:8787   ← é o Tailscale, não use
172.27.0.1:8787      ← é uma rede interna do Windows, não use
192.168.1.10:8787    ← ESTE é o notebook no Wi-Fi de casa
```

**Anote `192.168.1.10:8787`.** É ele que você vai digitar no iPhone.

Se o Windows abrir uma janela perguntando se o Python pode usar a rede, marque **Redes privadas** e clique em Permitir.

## Passo 2: instalar o iTunes e o iCloud do site da Apple

O Sideloadly precisa deles para enxergar o iPhone pelo cabo. **Têm que ser as versões "web", não as da Microsoft Store.** Os botões do site da Apple hoje levam para a Microsoft Store, por isso use os links diretos abaixo. São os mesmos que o site do Sideloadly indica, e o arquivo vem dos servidores da própria Apple.

1. **Desinstale o iTunes da Microsoft Store**, que já está no seu notebook: Configurações > Aplicativos > Aplicativos instalados > iTunes > ⋯ > Desinstalar. Se houver iCloud da Microsoft Store, desinstale também.
2. **iTunes (64 bits), cerca de 193 MB:** https://www.apple.com/itunes/download/win64
   O download do `iTunes64Setup.exe` começa sozinho. Abra o arquivo e instale.
3. **iCloud, cerca de 154 MB:** https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe
   O download do `iCloudSetup.exe` começa sozinho. Abra o arquivo e instale. É uma versão de 2020, e é ela mesma que o Sideloadly indica. Você não precisa entrar na conta no iCloud.
4. Reinicie o notebook.

## Passo 3: instalar o Sideloadly

1. Abra **sideloadly.io** e baixe a versão para Windows.
2. Instale como qualquer programa: avançar, avançar, concluir.

## Passo 4: instalar o app no iPhone

1. Ligue o iPhone no notebook pelo cabo.
2. No iPhone vai aparecer **"Confiar neste computador?"**. Toque em **Confiar** e digite o código do iPhone.
3. Abra o Sideloadly. No campo de cima ele deve mostrar o nome do seu iPhone.
4. Arraste o arquivo `C:\dev\sync-iphone-pc\_local\artifacts\SyncPC.ipa` para dentro da janela do Sideloadly. O arquivo também pode ser escolhido clicando no ícone do IPA.
5. No campo **Apple account**, digite o e-mail do seu Apple ID.
6. Clique em **Start**.
7. Ele pede a **senha do Apple ID**. Você digita lá, no Sideloadly; a senha vai para a Apple. Se a Apple mandar um código de verificação para o iPhone, digite o código também.
8. Espere aparecer **"Done"** na parte de baixo da janela.

**Se der erro aqui:** tire um print da janela do Sideloadly ou copie a mensagem e me mande. Esse erro também é um resultado do teste: mostra se a conta grátis aceita esse tipo de app.

## Passo 5: liberar o app no iPhone

O iPhone bloqueia apps instalados assim até você liberar.

1. **Ligar o Modo de Desenvolvedor:**
   - Ajustes > Privacidade e Segurança, role até o fim, toque em **Modo de Desenvolvedor** e ligue.
   - O iPhone pede para reiniciar. Reinicie.
   - Depois de ligar de novo, ele pergunta se quer ativar. Toque em **Ativar** e digite o código.
   - Essa opção só aparece depois do Passo 4.
2. **Confiar no seu Apple ID:**
   - Ajustes > Geral > **VPN e Gerenciamento de Dispositivo**.
   - Toque no seu e-mail e depois em **Confiar**.

Agora o app **Sync PC** abre normalmente.

## Passo 6: configurar o app

Abra o **Sync PC** e siga a tela de cima para baixo:

1. No campo do endereço, digite **`192.168.1.10:8787`**.
2. Toque em **Testar conexão**. O iPhone pergunta se o app pode acessar a **Rede Local**: toque em **Permitir**. Isso precisa ser feito agora, com o app aberto.
   - Na janela do receptor, no notebook, deve aparecer uma linha nova.
3. Toque em **Permitir acesso às fotos** e escolha **Permitir Acesso Total**. "Selecionar fotos" não serve.
4. Toque em **Ativar envio automático**.
   - A tela deve dizer que ativou.
   - No receptor deve aparecer **"envio ativado"**. A sua foto mais recente entra na fila de envio do iPhone e chega quando ele decidir mandar: **"Recebido … origem: app"**. Pode ser na hora ou demorar.

## Passo 7: o teste de verdade

1. Volte para a tela inicial **arrastando de baixo para cima**. **Não feche o app** pela lista de apps abertos.
2. Abra a câmera, tire 3 ou 4 fotos e grave um vídeo curto.
3. Deixe o iPhone no Wi-Fi, **carregando e com a tela bloqueada**.
4. Deixe o notebook ligado, com a janela do receptor aberta, e espere. Quem decide a hora de enviar é o iPhone. Pode levar minutos ou algumas horas.

## Como saber se funcionou

Olhe a janela do receptor:

| O que aparece | O que quer dizer |
|---|---|
| `Recebido ... origem: app` | A foto do teste inicial chegou. A conexão funciona. |
| `iPhone (extensao): process chamado` | O iPhone acordou o envio sozinho. |
| **`Recebido ... origem: extensao`** | **Deu certo: uma foto chegou sozinha, com o app fechado.** |
| `iOS perguntou sobre envio retomável` | Normal, o iPhone checa antes de mandar. |
| `iPhone (extensao): erro` | Algo falhou. Me mande. |

As fotos que chegaram ficam em `C:\dev\sync-iphone-pc\_local\backups\fotos-recebidas\`, separadas por ano e mês.

**Depois, me mande:** um print da janela do receptor, ou o arquivo `C:\dev\sync-iphone-pc\_local\artifacts\receptor.log`, ou o erro exato do passo em que parou.

## Problemas comuns

- **"Testar conexão" falha:**
  - Confira se digitou `192.168.1.10:8787` e se o iPhone está no Wi-Fi de casa, não no 4G/5G.
  - Se ainda falhar, deixe o Wi-Fi do notebook como rede **Privada**: Configurações > Rede e Internet > Wi-Fi > nome da rede > Tipo de perfil de rede > Privada.
- **O endereço mudou:** o roteador pode dar outro número ao notebook outro dia. Use sempre o que começa com `192.168.` na janela do receptor.
- **Passaram 7 dias e o app não abre:** repita o Passo 4. Não perde nada.
- **iCloud Fotos:** há relatos de que, com o iCloud Fotos ligado, o iPhone não dispara o envio sozinho. Se em algumas horas não aparecer `origem: extensao`, desligue o iCloud Fotos em Ajustes > [seu nome] > iCloud > Fotos e teste de novo.

## Teste 2: pasta do notebook no app Arquivos do iPhone

**O que testa:** se o iPhone mostra uma pasta do notebook dentro do app **Arquivos**, para você abrir e salvar no iPhone o que estiver lá (PDF, planilha, vídeo). É o caminho do PC para o iPhone. Nesta versão a pasta é **só leitura**: dá para abrir e copiar arquivos dela, mas não para apagar ou mandar arquivos para ela pelo iPhone.

**Qual pasta:** `C:\dev\sync-iphone-pc\_local\backups\para-o-iphone`. Já deixei um arquivo de teste nela, `teste-do-notebook.txt`. Ponha ali o que quiser ver no iPhone, por exemplo um PDF.

1. **Atualize o receptor:** na janela dele aperte **Ctrl+C** e rode de novo:
   ```powershell
   python C:\dev\sync-iphone-pc\receptor\receptor.py
   ```
   Ele deve mostrar a linha "Para o iPhone (aparece no app Arquivos): …".
2. **Instale o app novo** pelo Sideloadly, igual da outra vez: arraste `C:\dev\sync-iphone-pc\_local\artifacts\SyncPC.ipa`, confira o Apple ID e clique em **Start**. Não precisa apagar o app antigo.
3. **Abra o Sync PC**, confira se o endereço é o do notebook (`192.168.1.10:8787`) e toque em **Testar conexão**.
4. Na seção **"4. Pasta do notebook no app Arquivos"**, toque em **Mostrar no app Arquivos**.
5. **Abra o app Arquivos** do iPhone, toque em **Navegar** e procure **"Notebook (192.168.1.10)"** em **Locais**. Se não aparecer, toque nos três pontinhos (⋯) no alto, depois em **Editar**, e ligue o **Notebook**.
6. Abra a pasta e toque no `teste-do-notebook.txt`.

**Como saber se deu certo:**

| Na janela do receptor | O que quer dizer |
|---|---|
| `iPhone (app): pasta adicionada ao app Arquivos` | O iOS aceitou a pasta |
| `iPhone (pasta): extensão de arquivos carregada` | A extensão de arquivos rodou |
| `iPhone listou a pasta /` | O app Arquivos leu a pasta do notebook |
| **`iPhone baixou /teste-do-notebook.txt`** | **Funcionou: o arquivo foi do PC para o iPhone** |
| `iPhone (app): pasta falhou` ou `iPhone (pasta): pedido falhou` | Algo falhou. Me mande a linha e o print da tela do app |

**Limites conhecidos desta versão:** só leitura; um arquivo apagado no notebook pode continuar aparecendo no iPhone até você remover e adicionar a pasta de novo; só funciona na mesma rede Wi-Fi do notebook.
