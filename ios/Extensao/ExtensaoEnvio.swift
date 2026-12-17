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
        var sobrou = false

        do {
            // 1. Confirma os jobs que terminaram (libera espaço na fila do iOS).
            for job in Envio.jobs(.acknowledge) {
                if encerrando { sobrou = true; break }
                if job.state == .succeeded {
                    estado.marcarEnviado(Envio.chave(job.resource))
                    confirmados += 1
                } else if job.state == .failed {
                    falhasFinais += 1
                }
                try biblioteca.performChangesAndWait {
                    PHAssetResourceUploadJobChangeRequest(for: job)?.acknowledge()
                }
            }

            // 2. Repete as falhas temporárias.
            for job in Envio.jobs(.retry) {
                if encerrando { sobrou = true; break }
                try biblioteca.performChangesAndWait {
                    PHAssetResourceUploadJobChangeRequest(for: job)?.retry(destination: nil)
                }
                repetidos += 1
            }

            // 3. Cria jobs para fotos e vídeos novos (desde a ativação no app).
            let naFila = Set(Envio.jobs(.process).map { Envio.chave($0.resource) })
            let enviados = estado.enviados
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
                    if enviados.contains(chave) || naFila.contains(chave) { continue }
                    let pedido = Envio.requisicao(base: cfg.base, desde: cfg.desde, recurso: recurso,
                                                  criada: asset.creationDate, origem: "extensao")
                    do {
                        try biblioteca.performChangesAndWait {
                            _ = PHAssetResourceUploadJobChangeRequest.creationRequestForJob(
                                destination: pedido, resource: recurso)
                        }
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
}

/// Estado guardado no próprio contêiner da extensão (sem App Group).
final class EstadoExtensao {
    private let padrao = UserDefaults.standard
    private let limiteEnviados = 20000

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

    var enviados: Set<String> {
        Set(padrao.stringArray(forKey: "enviados") ?? [])
    }

    func marcarEnviado(_ chave: String) {
        var lista = padrao.stringArray(forKey: "enviados") ?? []
        guard !lista.contains(chave) else { return }
        lista.append(chave)
        if lista.count > limiteEnviados { lista.removeFirst(lista.count - limiteEnviados) }
        padrao.set(lista, forKey: "enviados")
    }
}
