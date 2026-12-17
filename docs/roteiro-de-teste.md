# Roteiro da prova técnica (custo zero)

**Objetivo:** confirmar, num iPhone real, que o iOS envia fotos novas para o notebook **sozinho, com o app fechado**, pela rede de casa.

**Custo:** zero. Sem Mac, sem conta paga da Apple.

## Antes de começar

- **iPhone com iOS 26.5 ou mais novo.** Veja em Ajustes > Geral > Sobre > Versão do iOS. Se for mais antigo, atualize antes.
- **iPhone e notebook no mesmo Wi-Fi.**
- **Python no notebook:** já está instalado (3.12).
- **iTunes baixado do site da Apple** (apple.com/itunes), não o da Microsoft Store. O Sideloadly precisa dele para enxergar o iPhone pelo cabo.

## Passo 1: ligar o receptor no notebook

```powershell
cd C:\dev\sync-iphone-pc
python receptor\receptor.py
```

A janela mostra os endereços do notebook. Use o que começa com `192.168.`, por exemplo `192.168.0.41:8787`. Deixe a janela aberta.

Na primeira vez, o Windows pergunta se o Python pode usar a rede. Marque **Redes privadas** e confirme.

Confira também que o Wi-Fi de casa está como rede **Privada**: Configurações > Rede e Internet > Wi-Fi > nome da rede > Tipo de perfil de rede.

Se o iPhone não achar o notebook, crie a regra do firewall abrindo o PowerShell como administrador:

```powershell
New-NetFirewallRule -DisplayName "Receptor Sync PC" -Direction Inbound -Protocol TCP -LocalPort 8787 -Profile Private -Action Allow
```

## Passo 2: baixar o app compilado

1. Abra o repositório no GitHub, aba **Actions**, fluxo **ios**, a última execução com ✓ verde.
2. Em **Artifacts**, baixe `SyncPC-ipa`. Vem um .zip com o `SyncPC.ipa` dentro.
3. Extraia para `C:\dev\sync-iphone-pc\_local\artifacts\`.

## Passo 3: instalar no iPhone com o Apple ID grátis

**Opção A, Sideloadly** (sideloadly.io):
1. Ligue o iPhone no notebook pelo cabo e toque em "Confiar".
2. Arraste o `SyncPC.ipa` para o Sideloadly.
3. Digite o seu Apple ID e clique em Start. A senha vai só para a Apple.

**Opção B, Impactor** (github.com/claration/impactor): é de código aberto. Os passos são parecidos.

**Depois de instalar, no iPhone:**
1. Ajustes > Privacidade e Segurança > **Modo de Desenvolvedor** > ligar e reiniciar. O iOS só mostra essa opção depois que um app de desenvolvedor é instalado.
2. Ajustes > Geral > VPN e Gerenciamento de Dispositivo > tocar no seu Apple ID > **Confiar**.

**Limites da conta grátis:** o app funciona por 7 dias; depois, reinstale. O máximo é 3 apps instalados desse jeito.

**Anote se der erro na instalação.** O texto exato do erro é um dos resultados da prova: mostra se a conta grátis aceita esse tipo de extensão.

## Passo 4: configurar o app no iPhone

Abra o **Sync PC** e siga a tela de cima para baixo:
1. Digite o endereço do notebook e toque em **Testar conexão**. O iOS pede permissão de **Rede Local**: toque em Permitir. Precisa ser agora, com o app aberto; em segundo plano o iOS nega sem avisar.
2. Toque em **Permitir acesso às fotos** e escolha **Permitir Acesso Total**.
3. Toque em **Ativar envio automático**. A foto mais recente entra na fila como primeiro teste.

A janela do receptor deve mostrar "app aberto", "teste de conexão" e "envio ativado".

## Passo 5: o teste de verdade

1. Feche o app: deslize para cima. **Não force o fechamento** pela lista de apps.
2. Tire 3 ou 4 fotos com a câmera e grave um vídeo curto.
3. Deixe o iPhone no Wi-Fi, de preferência carregando e com a tela bloqueada.
4. Espere. O iOS decide quando roda: pode levar minutos ou horas. Sem Mac não temos o "modo de teste" que força o envio na hora.

## Como ler o resultado

Na janela do receptor, ou no arquivo `_local\artifacts\receptor.log`:

| O que aparece | O que significa |
|---|---|
| `iPhone (extensao): process chamado` | O iOS acordou a extensão sozinho. Anote o horário. |
| `Recebido ... origem: extensao` | **Uma foto nova chegou com o app fechado. É o que queremos provar.** |
| `Recebido ... origem: app` | Chegou a foto do primeiro teste, a que entrou na fila quando você ativou. |
| `iOS perguntou sobre envio retomável` | Normal: o iOS checa antes de enviar. |
| `iPhone (extensao): erro` | Guarde a linha inteira do registro. |

As fotos ficam em `C:\dev\sync-iphone-pc\_local\backups\fotos-recebidas\AAAA\MM\`.

**Segundo teste:** se o iCloud Fotos estiver ligado, repita com ele desligado, ou o contrário. Há relatos de que, com o iCloud Fotos ligado, o iOS não dispara.

## Resultado esperado de cada pergunta

| Pergunta | Onde se vê |
|---|---|
| A conta grátis instala o app com a extensão? | Passo 3 |
| A extensão é aceita pelo iOS? | Passo 4.3: "Envio automático ativado", sem erro |
| O envio chega ao notebook pela rede local? | "Recebido ... origem: app" |
| O iOS envia sozinho, com o app fechado? | "Recebido ... origem: extensao" |
| Quanto tempo o iOS demora? | Horário da foto comparado com o horário de "Recebido" |
