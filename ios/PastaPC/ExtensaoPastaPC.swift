import FileProvider
import UniformTypeIdentifiers

/// Extensão de arquivos: mostra no app Arquivos do iPhone a pasta que o
/// receptor do notebook compartilha (`/pasta/...`). Só leitura nesta prova.
///
/// O endereço do notebook vem no identificador do domínio (ex.:
/// "192.168.1.10:8787"), que o app cria; assim não precisamos de App Group.
final class ExtensaoPastaPC: NSObject, NSFileProviderReplicatedExtension {
    let dominio: NSFileProviderDomain
    let base: URL?

    required init(domain: NSFileProviderDomain) {
        dominio = domain
        base = URL(string: "http://" + domain.identifier.rawValue)
        super.init()
        PastaRelato.enviar(base, evento: "extensão de arquivos carregada")
    }

    func invalidate() {}

    // MARK: itens

    func item(for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        if identifier == .rootContainer {
            completionHandler(ItemPasta.raiz, nil)
            return Progress()
        }
        if identifier == .trashContainer || identifier == .workingSet {
            completionHandler(nil, NSFileProviderError(.noSuchItem))
            return Progress()
        }
        let caminho = identifier.rawValue
        Servidor.pedirJSON(base, "/pasta/item", caminho: caminho) { json, erro in
            if let erro { completionHandler(nil, erro); return }
            guard let dados = json?["item"] as? [String: Any], let item = ItemPasta(json: dados) else {
                completionHandler(nil, NSFileProviderError(.noSuchItem)); return
            }
            completionHandler(item, nil)
        }
        return Progress()
    }

    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier,
                       version requestedVersion: NSFileProviderItemVersion?,
                       request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        let progresso = Progress(totalUnitCount: 100)
        let caminho = itemIdentifier.rawValue
        guard let url = Servidor.url(base, "/pasta/arquivo", caminho: caminho) else {
            completionHandler(nil, nil, NSFileProviderError(.serverUnreachable))
            return progresso
        }
        Servidor.pedirJSON(base, "/pasta/item", caminho: caminho) { json, erro in
            if let erro { completionHandler(nil, nil, erro); return }
            guard let dados = json?["item"] as? [String: Any], let item = ItemPasta(json: dados) else {
                completionHandler(nil, nil, NSFileProviderError(.noSuchItem)); return
            }
            let tarefa = URLSession.shared.downloadTask(with: url) { temporario, resposta, erro in
                let codigo = (resposta as? HTTPURLResponse)?.statusCode ?? 0
                guard erro == nil, codigo == 200, let temporario else {
                    PastaRelato.enviar(self.base, evento: "download falhou",
                                       extras: ["caminho": caminho, "codigo": codigo,
                                                "erro": erro.map { "\($0)" } ?? ""])
                    completionHandler(nil, nil, Servidor.erro(codigo: codigo, erro: erro))
                    return
                }
                // O arquivo temporário do URLSession some quando este bloco termina.
                let destino = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension((item.filename as NSString).pathExtension)
                do {
                    try FileManager.default.moveItem(at: temporario, to: destino)
                    progresso.completedUnitCount = 100
                    completionHandler(destino, item, nil)
                } catch {
                    completionHandler(nil, nil, error)
                }
            }
            progresso.addChild(tarefa.progress, withPendingUnitCount: 100)
            tarefa.resume()
        }
        return progresso
    }

    // MARK: alterações (só leitura nesta prova)

    func createItem(basedOn itemTemplate: NSFileProviderItem, fields: NSFileProviderItemFields,
                    contents url: URL?, options: NSFileProviderCreateItemOptions = [],
                    request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        completionHandler(nil, [], false, NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }

    func modifyItem(_ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion,
                    changedFields: NSFileProviderItemFields, contents newContents: URL?,
                    options: NSFileProviderModifyItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        completionHandler(nil, [], false, NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }

    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion,
                    options: NSFileProviderDeleteItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (Error?) -> Void) -> Progress {
        completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }

    // MARK: listagem

    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier,
                    request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        switch containerItemIdentifier {
        case .workingSet, .trashContainer:
            return ListagemVazia()
        case .rootContainer:
            return ListagemPasta(base: base, caminho: "")
        default:
            return ListagemPasta(base: base, caminho: containerItemIdentifier.rawValue)
        }
    }
}

// MARK: - Item

final class ItemPasta: NSObject, NSFileProviderItem {
    let itemIdentifier: NSFileProviderItemIdentifier
    let parentItemIdentifier: NSFileProviderItemIdentifier
    let filename: String
    let ehPasta: Bool
    let tamanho: Int
    let modificado: Date

    static let raiz = ItemPasta(identificador: .rootContainer, pai: .rootContainer,
                                nome: "Notebook", pasta: true, tamanho: 0, modificado: Date(timeIntervalSince1970: 0))

    init(identificador: NSFileProviderItemIdentifier, pai: NSFileProviderItemIdentifier,
         nome: String, pasta: Bool, tamanho: Int, modificado: Date) {
        itemIdentifier = identificador
        parentItemIdentifier = pai
        filename = nome
        ehPasta = pasta
        self.tamanho = tamanho
        self.modificado = modificado
    }

    /// JSON do receptor: {"nome", "caminho", "pasta", "tamanho", "modificado"}.
    convenience init?(json: [String: Any]) {
        guard let nome = json["nome"] as? String, let caminho = json["caminho"] as? String else { return nil }
        let pai = (caminho as NSString).deletingLastPathComponent
        self.init(identificador: NSFileProviderItemIdentifier(caminho),
                  pai: pai.isEmpty ? .rootContainer : NSFileProviderItemIdentifier(pai),
                  nome: nome,
                  pasta: json["pasta"] as? Bool ?? false,
                  tamanho: (json["tamanho"] as? NSNumber)?.intValue ?? 0,
                  modificado: Date(timeIntervalSince1970: (json["modificado"] as? NSNumber)?.doubleValue ?? 0))
    }

    var contentType: UTType {
        if ehPasta { return .folder }
        return UTType(filenameExtension: (filename as NSString).pathExtension) ?? .data
    }

    var capabilities: NSFileProviderItemCapabilities {
        ehPasta ? [.allowsReading, .allowsContentEnumerating] : [.allowsReading]
    }

    var documentSize: NSNumber? { ehPasta ? nil : NSNumber(value: tamanho) }
    var contentModificationDate: Date? { modificado }
    var creationDate: Date? { modificado }

    var itemVersion: NSFileProviderItemVersion {
        let versao = Data("\(tamanho)-\(modificado.timeIntervalSince1970)".utf8)
        return NSFileProviderItemVersion(contentVersion: versao, metadataVersion: versao)
    }
}

// MARK: - Listagens

/// Lista uma pasta do notebook. A âncora é a hora da última listagem: a cada
/// pedido de mudanças, relista e devolve tudo como atualizado.
final class ListagemPasta: NSObject, NSFileProviderEnumerator {
    let base: URL?
    let caminho: String

    init(base: URL?, caminho: String) {
        self.base = base
        self.caminho = caminho
    }

    func invalidate() {}

    private func listar(_ pronto: @escaping ([ItemPasta]?, Error?) -> Void) {
        Servidor.pedirJSON(base, "/pasta/lista", caminho: caminho) { json, erro in
            if let erro { pronto(nil, erro); return }
            let itens = (json?["itens"] as? [[String: Any]] ?? []).compactMap(ItemPasta.init(json:))
            pronto(itens, nil)
        }
    }

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        listar { itens, erro in
            if let erro { observer.finishEnumeratingWithError(erro); return }
            observer.didEnumerate(itens ?? [])
            observer.finishEnumerating(upTo: nil)
        }
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        listar { itens, erro in
            if let erro { observer.finishEnumeratingWithError(erro); return }
            observer.didUpdate(itens ?? [])
            observer.finishEnumeratingChanges(upTo: Ancora.agora(), moreComing: false)
        }
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        completionHandler(Ancora.agora())
    }
}

final class ListagemVazia: NSObject, NSFileProviderEnumerator {
    func invalidate() {}

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        observer.finishEnumerating(upTo: nil)
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        observer.finishEnumeratingChanges(upTo: anchor, moreComing: false)
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        completionHandler(NSFileProviderSyncAnchor(Data("0".utf8)))
    }
}

enum Ancora {
    static func agora() -> NSFileProviderSyncAnchor {
        NSFileProviderSyncAnchor(Data("\(Date().timeIntervalSince1970)".utf8))
    }
}

// MARK: - Conversa com o receptor

enum Servidor {
    static func url(_ base: URL?, _ rota: String, caminho: String) -> URL? {
        guard let base, var partes = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        partes.path = rota
        if !caminho.isEmpty { partes.queryItems = [URLQueryItem(name: "caminho", value: caminho)] }
        return partes.url
    }

    static func erro(codigo: Int, erro: Error?) -> Error {
        if codigo == 404 { return NSFileProviderError(.noSuchItem) }
        return NSFileProviderError(.serverUnreachable)
    }

    static func pedirJSON(_ base: URL?, _ rota: String, caminho: String,
                          pronto: @escaping ([String: Any]?, Error?) -> Void) {
        guard let url = url(base, rota, caminho: caminho) else {
            pronto(nil, NSFileProviderError(.serverUnreachable)); return
        }
        var pedido = URLRequest(url: url, timeoutInterval: 15)
        pedido.httpMethod = "GET"
        URLSession.shared.dataTask(with: pedido) { dados, resposta, erro in
            let codigo = (resposta as? HTTPURLResponse)?.statusCode ?? 0
            guard erro == nil, codigo == 200, let dados,
                  let json = try? JSONSerialization.jsonObject(with: dados) as? [String: Any] else {
                PastaRelato.enviar(base, evento: "pedido falhou",
                                   extras: ["rota": rota, "caminho": caminho, "codigo": codigo,
                                            "erro": erro.map { "\($0)" } ?? ""])
                pronto(nil, Self.erro(codigo: codigo, erro: erro))
                return
            }
            pronto(json, nil)
        }.resume()
    }
}

/// Linha no registro do receptor (POST /log), sem esperar resposta.
enum PastaRelato {
    static func enviar(_ base: URL?, evento: String, extras: [String: Any] = [:]) {
        guard let base, let url = Servidor.url(base, "/log", caminho: "") else { return }
        var corpo = extras
        corpo["origem"] = "pasta"
        corpo["evento"] = evento
        corpo["hora_iphone"] = ISO8601DateFormatter().string(from: Date())
        var pedido = URLRequest(url: url, timeoutInterval: 5)
        pedido.httpMethod = "POST"
        pedido.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pedido.httpBody = try? JSONSerialization.data(withJSONObject: corpo)
        URLSession.shared.dataTask(with: pedido).resume()
    }
}
