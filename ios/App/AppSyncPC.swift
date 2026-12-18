import FileProvider
import Photos
import SwiftUI

@main
struct AppSyncPC: App {
    var body: some Scene {
        WindowGroup { TelaPrincipal() }
    }
}

@MainActor
final class Modelo: ObservableObject {
    @Published var endereco: String = UserDefaults.standard.string(forKey: "endereco") ?? ""
    @Published var mensagem = "Siga os passos de cima para baixo."
    @Published var conexao: String = "não testada"
    @Published var statusFotos: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var extensaoAtiva = false
    @Published var contagem = Contagem()
    @Published var ocupado = false
    @Published var pasta = "não adicionada"

    var base: URL? { Envio.base(deTexto: endereco) }

    func atualizar() {
        statusFotos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard statusFotos == .authorized else { return }
        extensaoAtiva = PHPhotoLibrary.shared().uploadJobExtensionEnabled
        contagem = Contagem.atual()
    }

    func testarConexao() async {
        guard let base else { mensagem = "Digite o endereço que o receptor mostra no notebook."; return }
        UserDefaults.standard.set(endereco, forKey: "endereco")
        ocupado = true
        defer { ocupado = false }
        var pedido = URLRequest(url: Envio.url(base: base, caminho: "/saude"), timeoutInterval: 8)
        pedido.httpMethod = "GET"
        do {
            let (_, resposta) = try await URLSession.shared.data(for: pedido)
            let codigo = (resposta as? HTTPURLResponse)?.statusCode ?? 0
            conexao = codigo == 200 ? "ok" : "respondeu \(codigo)"
            mensagem = codigo == 200 ? "Notebook encontrado." : "O notebook respondeu \(codigo)."
            await Relato.enviar(base: base, origem: "app", evento: "teste de conexão")
        } catch {
            conexao = "falhou"
            mensagem = "Não achei o notebook: \(error.localizedDescription). Confira o endereço, o Wi-Fi e a permissão de Rede Local em Ajustes."
        }
    }

    func permitirFotos() async {
        statusFotos = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        mensagem = statusFotos == .authorized
            ? "Acesso total às fotos liberado."
            : "É preciso escolher \"Permitir Acesso Total\" em Ajustes > Privacidade > Fotos."
        atualizar()
    }

    /// Liga a extensão e cria um primeiro job com a foto mais recente.
    /// Esse job leva o endereço do notebook e a data de corte até a extensão.
    func ativar() async {
        guard let base else { mensagem = "Teste a conexão primeiro."; return }
        guard statusFotos == .authorized else { mensagem = "Libere o acesso total às fotos primeiro."; return }
        ocupado = true
        defer { ocupado = false }
        do {
            try PHPhotoLibrary.shared().setUploadJobExtensionEnabled(true)
        } catch {
            let e = error as NSError
            if e.code != 3202 { // 3202 = já estava ativada
                mensagem = "O iOS recusou ativar o envio: \(e.domain) \(e.code) \(e.localizedDescription)"
                await Relato.enviar(base: base, origem: "app", evento: "ativar falhou",
                                    extras: ["dominio": e.domain, "codigo": e.code])
                return
            }
        }
        let desde = Date()
        let opcoes = PHFetchOptions()
        opcoes.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opcoes.fetchLimit = 1
        guard let ultima = PHAsset.fetchAssets(with: opcoes).firstObject else {
            mensagem = "Envio ativado, mas não achei nenhuma foto para o primeiro teste."
            return
        }
        let recursos = Envio.recursosParaEnviar(ultima)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for recurso in recursos {
                    let pedido = Envio.requisicao(base: base, desde: desde, recurso: recurso,
                                                  criada: ultima.creationDate, origem: "app")
                    _ = PHAssetResourceUploadJobChangeRequest.creationRequestForJob(
                        destination: pedido, resource: recurso)
                }
            }
            mensagem = "Envio automático ativado. A foto mais recente entrou na fila; fotos novas a partir de agora vão sozinhas quando o iOS liberar."
            await Relato.enviar(base: base, origem: "app", evento: "envio ativado",
                                extras: ["recursos_na_fila": recursos.count])
        } catch {
            let e = error as NSError
            mensagem = "Ativado, mas o primeiro job falhou: \(e.domain) \(e.code) \(e.localizedDescription)"
            await Relato.enviar(base: base, origem: "app", evento: "primeiro job falhou",
                                extras: ["dominio": e.domain, "codigo": e.code])
        }
        atualizar()
    }

    func desativar() async {
        do {
            try PHPhotoLibrary.shared().setUploadJobExtensionEnabled(false)
            mensagem = "Envio automático desativado."
        } catch {
            mensagem = "Não consegui desativar: \(error.localizedDescription)"
        }
        if let base { await Relato.enviar(base: base, origem: "app", evento: "envio desativado") }
        atualizar()
    }

    /// Cria o "local" Notebook no app Arquivos. O identificador do domínio leva
    /// o endereço do notebook até a extensão de arquivos (sem App Group).
    func mostrarPasta() async {
        guard let base, let host = base.host else { mensagem = "Teste a conexão primeiro."; return }
        let endereco = base.port.map { "\(host):\($0)" } ?? host
        let dominio = NSFileProviderDomain(identifier: NSFileProviderDomainIdentifier(rawValue: endereco),
                                           displayName: "Notebook (\(host))")
        ocupado = true
        defer { ocupado = false }
        do {
            for antigo in try await NSFileProviderManager.domains() where antigo.identifier != dominio.identifier {
                try await NSFileProviderManager.remove(antigo)
            }
            try await NSFileProviderManager.add(dominio)
            NSFileProviderManager(for: dominio)?.signalEnumerator(for: .workingSet) { _ in }
            pasta = "adicionada"
            mensagem = "Pronto. Abra o app Arquivos, toque em Navegar e procure \"Notebook (\(host))\" em Locais."
            await Relato.enviar(base: base, origem: "app", evento: "pasta adicionada ao app Arquivos")
        } catch {
            let e = error as NSError
            pasta = "falhou"
            mensagem = "O iOS recusou a pasta do notebook: \(e.domain) \(e.code) \(e.localizedDescription)"
            await Relato.enviar(base: base, origem: "app", evento: "pasta falhou",
                                extras: ["dominio": e.domain, "codigo": e.code, "descricao": e.localizedDescription])
        }
    }

    func removerPasta() async {
        do {
            try await NSFileProviderManager.removeAllDomains()
            pasta = "removida"
            mensagem = "A pasta do notebook saiu do app Arquivos."
        } catch {
            mensagem = "Não consegui remover: \(error.localizedDescription)"
        }
    }

    func relatarAbertura() async {
        guard let base else { return }
        var extras = contagem.dicionario
        extras["extensao_ativa"] = extensaoAtiva
        await Relato.enviar(base: base, origem: "app", evento: "app aberto", extras: extras)
    }
}

struct TelaPrincipal: View {
    @StateObject private var m = Modelo()
    @Environment(\.scenePhase) private var fase

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Notebook") {
                    TextField("Ex.: 192.168.0.41:8787", text: $m.endereco)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Testar conexão") { Task { await m.testarConexao() } }
                    LabeledContent("Conexão", value: m.conexao)
                }
                Section("2. Fotos") {
                    LabeledContent("Acesso", value: descricao(m.statusFotos))
                    Button("Permitir acesso às fotos") { Task { await m.permitirFotos() } }
                }
                Section("3. Envio automático") {
                    LabeledContent("Extensão", value: m.extensaoAtiva ? "ativada" : "desativada")
                    Button("Ativar envio automático") { Task { await m.ativar() } }
                    Button("Desativar", role: .destructive) { Task { await m.desativar() } }
                }
                Section("4. Pasta do notebook no app Arquivos") {
                    LabeledContent("Pasta", value: m.pasta)
                    Button("Mostrar no app Arquivos") { Task { await m.mostrarPasta() } }
                    Button("Remover do app Arquivos", role: .destructive) { Task { await m.removerPasta() } }
                }
                Section("Fila do iOS") {
                    LabeledContent("Na fila", value: "\(m.contagem.registrados)")
                    LabeledContent("Enviando", value: "\(m.contagem.pendentes)")
                    LabeledContent("Enviados (a confirmar)", value: "\(m.contagem.enviados)")
                    LabeledContent("Falharam", value: "\(m.contagem.falhos)")
                    Button("Atualizar") { m.atualizar() }
                }
                Section {
                    Text(m.mensagem).font(.callout)
                    if m.ocupado { ProgressView() }
                }
            }
            .navigationTitle("Sync PC (prova)")
        }
        .onAppear { m.atualizar() }
        .onChange(of: fase) { _, nova in
            if nova == .active {
                m.atualizar()
                Task { await m.relatarAbertura() }
            }
        }
    }

    private func descricao(_ s: PHAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "total"
        case .limited: return "limitado (precisa ser total)"
        case .denied: return "negado"
        case .restricted: return "restrito"
        case .notDetermined: return "não pedido"
        @unknown default: return "desconhecido"
        }
    }
}
