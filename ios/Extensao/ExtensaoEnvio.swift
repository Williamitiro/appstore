import ExtensionFoundation
import Foundation
import Photos

/// Extensão que o iOS acorda em segundo plano para enviar fotos ao notebook.
/// API do iOS 26.1 (PHBackgroundResourceUploadExtension). No iOS 27 ela está
/// marcada como obsoleta, mas continua funcionando; escolhida porque compila
/// com o Xcode 26 das máquinas grátis do GitHub e roda em iOS 26.5 ou mais novo (fetchJobs(action: .process) e creationRequestForJob exigem 26.4/26.5).
@main
final class ExtensaoEnvio: PHBackgroundResourceUploadExtension {
    private let trava = NSLock()
    private var encerrar = false

    required init() {}

    private var encerrando: Bool {
        trava.lock()
        defer { trava.unlock() }
        return encerrar
    }

    func notifyTermination() {
        trava.lock()
        encerrar = true
        trava.unlock()
    }

    func process() -> PHBackgroundResourceUploadProcessingResult {
        trava.lock()
        encerrar = false
        trava.unlock()

        let estado = EstadoExtensao()
        estado.aprenderConfiguracao()
        guard let cfg = estado.configuracao else {
            // Ainda não há nenhum job criado pelo app: nada a fazer.
            return .completed
        }
        let inicio = Date()
        Relato.enviarEsperando(base: cfg.base, origem: "extensao", evento: "process chamado",
                               extras: Contagem.atual().dicionario)

        let biblioteca = PHPhotoLibrary.shared()
        var confirmados = 0
        var falhasFinais = 0
        var repetidos = 0
        var criados = 0
        var chavesDiferentes = 0
        var exemploChaves: [String: String]?
        var sobrou = false

        do {
            // 1. Repete uma vez as falhas temporárias (queda de rede, notebook
            //    desligado). Erro definitivo não é repetido: é confirmado abaixo.
            var repetidosAgora = Set<String>()
            for job in Envio.jobs(.retry) {
                if encerrando { sobrou = true; break }
                if Self.falhaDefinitiva(job) { continue }
                try biblioteca.performChangesAndWait {
                    PHAssetResourceUploadJobChangeRequest(for: job)?.retry(destination: nil)
                }
                repetidosAgora.insert(job.localIdentifier)
                repetidos += 1
            }

            // 2. Anota o resultado e só então confirma os jobs terminados
            //    (a confirmação apaga o job e libera espaço na fila do iOS).
            for job in Envio.jobs(.acknowledge) where !repetidosAgora.contains(job.localIdentifier) {
                if encerrando { sobrou = true; break }
                let chave = Envio.chave(job)
                if job.state == .succeeded {
                    estado.marcarPedido(chave)
                    confirmados += 1
                    // Diagnóstico da causa do reenvio em loop do primeiro teste.
                    let doRecurso = Envio.chave(job.resource)
                    if doRecurso != chave {
                        chavesDiferentes += 1
                        if exemploChaves == nil {
                            exemploChaves = ["do_destino": chave, "do_recurso": doRecurso]
                        }
                    }
                } else if job.state == .failed {
                    estado.marcarFalha(chave)
                    falhasFinais += 1
                }
                try biblioteca.performChangesAndWait {
                    PHAssetResourceUploadJobChangeRequest(for: job)?.acknowledge()
                }
            }

            // 3. Cria jobs para fotos e vídeos novos (desde a ativação no app).
            //    Cada foto ganha job uma única vez: a chave entra em `pedidos`
            //    na criação, calculada do mesmo jeito que a conferência abaixo.
            var naFila = Set<String>()
            for job in Envio.jobs(.process) {
                let chave = Envio.chave(job)
                naFila.insert(chave)
                estado.marcarPedido(chave)
            }
            let opcoes = PHFetchOptions()
            opcoes.predicate = NSPredicate(format: "creationDate >= %@", cfg.desde as NSDate)
            opcoes.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let assets = PHAsset.fetchAssets(with: opcoes)
            var erroCriacao: Error?
            assets.enumerateObjects { asset, _, parar in
                if self.encerrando {
                    sobrou = true
                    parar.pointee = true
                    return
                }
                for recurso in Envio.recursosParaEnviar(asset) {
                    let chave = Envio.chave(recurso)
                    if naFila.contains(chave) || !estado.podeCriar(chave) { continue }
                    let pedido = Envio.requisicao(base: cfg.base, desde: cfg.desde, recurso: recurso,
                                                  criada: asset.creationDate, origem: "extensao")
                    do {
                        try biblioteca.performChangesAndWait {
                            _ = PHAssetResourceUploadJobChangeRequest.creationRequestForJob(
                                destination: pedido, resource: recurso)
                        }
                        estado.marcarPedido(chave)
                        criados += 1
                    } catch {
                        erroCriacao = error
                        sobrou = true
                        parar.pointee = true
                        return
                    }
                }
            }
            if let erroCriacao, !Envio.ehLimite(erroCriacao) { throw erroCriacao }

            let contagem = Contagem.atual()
            var extras = contagem.dicionario
            extras["confirmados"] = confirmados
            extras["falhas_finais"] = falhasFinais
            extras["repetidos"] = repetidos
            extras["criados"] = criados
            extras["pedidos_guardados"] = estado.totalPedidos
            extras["chaves_diferentes"] = chavesDiferentes
            if let exemploChaves { extras["exemplo_chaves"] = exemploChaves }
            extras["segundos"] = Int(Date().timeIntervalSince(inicio))
            Relato.enviarEsperando(base: cfg.base, origem: "extensao", evento: "process terminou", extras: extras)
            return (sobrou || contagem.emAndamento > 0) ? .processing : .completed
        } catch {
            let e = error as NSError
            Relato.enviarEsperando(base: cfg.base, origem: "extensao", evento: "erro",
                                   extras: ["dominio": e.domain, "codigo": e.code,
                                            "descricao": e.localizedDescription])
            return Envio.ehLimite(error) ? .processing : .failure
        }
    }

    /// Erros que a Apple manda confirmar em vez de repetir: resposta ruim do
    /// servidor ou falta de autenticação.
    private static func falhaDefinitiva(_ job: PHAssetResourceUploadJob) -> Bool {
        guard let erro = job.error else { return false }
        let e = erro as NSError
        return e.domain == NSURLErrorDomain
            && (e.code == NSURLErrorBadServerResponse || e.code == NSURLErrorUserAuthenticationRequired)
    }
}

/// Estado guardado no próprio contêiner da extensão (sem App Group).
final class EstadoExtensao {
    private let padrao = UserDefaults.standard
    private let limitePedidos = 20000
    /// Depois de uma falha final, espera este tempo antes de tentar a foto de novo.
    private let esperaAposFalha: TimeInterval = 30 * 60

    /// Fotos que já ganharam job (entregues ou a caminho). Nunca ganham outro,
    /// a não ser depois de uma falha final e da espera acima.
    private var pedidos: [String]
    private var conjuntoPedidos: Set<String>
    private var falhas: [String: Double]

    init() {
        pedidos = padrao.stringArray(forKey: "pedidos") ?? []
        conjuntoPedidos = Set(pedidos)
        falhas = (padrao.dictionary(forKey: "falhas") as? [String: Double]) ?? [:]
    }

    var totalPedidos: Int { pedidos.count }

    var configuracao: (base: URL, desde: Date)? {
        guard let texto = padrao.string(forKey: "base"), let base = URL(string: texto) else { return nil }
        let desde = padrao.double(forKey: "desde")
        return (base, Date(timeIntervalSince1970: desde))
    }

    /// Lê endereço e data de corte do job mais recente criado pelo app.
    func aprenderConfiguracao() {
        let todos = Envio.jobs(.process) + Envio.jobs(.acknowledge) + Envio.jobs(.retry)
        let configs = todos.compactMap { job -> (base: URL, desde: Date)? in
            guard let url = job.destination.url else { return nil }
            return Envio.configuracao(deDestino: url)
        }
        guard let maisRecente = configs.max(by: { $0.desde < $1.desde }) else { return }
        if let atual = configuracao, atual.desde > maisRecente.desde { return }
        padrao.set(maisRecente.base.absoluteString, forKey: "base")
        padrao.set(maisRecente.desde.timeIntervalSince1970, forKey: "desde")
    }

    func podeCriar(_ chave: String) -> Bool {
        if conjuntoPedidos.contains(chave) { return false }
        if let quando = falhas[chave], Date().timeIntervalSince1970 - quando < esperaAposFalha { return false }
        return true
    }

    func marcarPedido(_ chave: String) {
        if falhas.removeValue(forKey: chave) != nil { padrao.set(falhas, forKey: "falhas") }
        guard conjuntoPedidos.insert(chave).inserted else { return }
        pedidos.append(chave)
        if pedidos.count > limitePedidos {
            pedidos.removeFirst(pedidos.count - limitePedidos)
            conjuntoPedidos = Set(pedidos)
        }
        padrao.set(pedidos, forKey: "pedidos")
    }

    /// Falha final: libera a foto para uma nova tentativa, mas só depois da espera.
    func marcarFalha(_ chave: String) {
        if conjuntoPedidos.remove(chave) != nil {
            pedidos.removeAll { $0 == chave }
            padrao.set(pedidos, forKey: "pedidos")
        }
        falhas[chave] = Date().timeIntervalSince1970
        padrao.set(falhas, forKey: "falhas")
    }
}
