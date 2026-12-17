import Foundation
import Photos

/// Código usado pelo app e pela extensão: monta o envio, lê a configuração
/// de volta a partir do destino dos jobs e conta a fila do iOS.
///
/// A configuração (endereço do notebook e data de corte) viaja dentro da URL
/// de destino de cada job: http://IP:PORTA/envio?desde=EPOCH. Assim a extensão
/// aprende o endereço sem precisar de App Group, o que reduz o risco de a
/// instalação com Apple ID grátis falhar.
enum Envio {
    static let caminho = "/envio"

    /// "192.168.0.41:8787" ou "http://192.168.0.41:8787" -> http://192.168.0.41:8787
    static func base(deTexto texto: String) -> URL? {
        var t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        let minusculo = t.lowercased()
        if !minusculo.hasPrefix("http://") && !minusculo.hasPrefix("https://") {
            t = "http://" + t
        }
        guard var c = URLComponents(string: t), c.host != nil else { return nil }
        c.path = ""
        c.query = nil
        return c.url
    }

    static func url(base: URL, caminho: String, consulta: [URLQueryItem]? = nil) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        c.path = caminho
        c.queryItems = consulta
        return c.url ?? base
    }

    /// `chave` identifica a foto (ver `chave(_:)`). Ela viaja no destino para a
    /// extensão saber, ao confirmar o job, qual foto foi entregue, sem depender
    /// de `job.resource`.
    static func destino(base: URL, desde: Date, chave: String? = nil) -> URL {
        var consulta = [URLQueryItem(name: "desde", value: String(Int(desde.timeIntervalSince1970)))]
        if let chave { consulta.append(URLQueryItem(name: "chave", value: chave)) }
        return url(base: base, caminho: caminho, consulta: consulta)
    }

    /// Lê de volta a chave da foto gravada no destino por `destino(base:desde:chave:)`.
    static func chave(deDestino destino: URL?) -> String? {
        guard let destino,
              let c = URLComponents(url: destino, resolvingAgainstBaseURL: false),
              c.path == caminho,
              let valor = c.queryItems?.first(where: { $0.name == "chave" })?.value,
              !valor.isEmpty
        else { return nil }
        return valor
    }

    /// Chave de um job: a do destino; em jobs antigos, sem ela, a do recurso.
    static func chave(_ job: PHAssetResourceUploadJob) -> String {
        chave(deDestino: job.destination.url) ?? chave(job.resource)
    }

    /// Lê endereço e data de corte de um destino criado por este app.
    static func configuracao(deDestino destino: URL) -> (base: URL, desde: Date)? {
        guard var c = URLComponents(url: destino, resolvingAgainstBaseURL: false),
              c.path == caminho,
              let valor = c.queryItems?.first(where: { $0.name == "desde" })?.value,
              let segundos = Double(valor)
        else { return nil }
        c.path = ""
        c.query = nil
        guard let base = c.url else { return nil }
        return (base, Date(timeIntervalSince1970: segundos))
    }

    static func requisicao(base: URL, desde: Date, recurso: PHAssetResource,
                           criada: Date?, origem: String) -> URLRequest {
        var r = URLRequest(url: destino(base: base, desde: desde, chave: chave(recurso)))
        r.httpMethod = "POST"
        let nome = recurso.originalFilename
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "sem-nome"
        r.setValue(nome, forHTTPHeaderField: "X-Nome-Arquivo")
        r.setValue(origem, forHTTPHeaderField: "X-Origem")
        r.setValue(tipo(recurso), forHTTPHeaderField: "X-Tipo")
        if let criada {
            r.setValue(ISO8601DateFormatter().string(from: criada), forHTTPHeaderField: "X-Criada")
        }
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return r
    }

    static func tipo(_ r: PHAssetResource) -> String {
        switch r.type {
        case .photo: return "foto"
        case .video: return "video"
        case .pairedVideo: return "live-video"
        default: return "outro-\(r.type.rawValue)"
        }
    }

    /// Original da foto, do vídeo e o vídeo da Live Photo.
    static func recursosParaEnviar(_ asset: PHAsset) -> [PHAssetResource] {
        let tipos: [PHAssetResourceType] = [.photo, .video, .pairedVideo]
        return PHAssetResource.assetResources(for: asset).filter { tipos.contains($0.type) }
    }

    static func chave(_ r: PHAssetResource) -> String {
        "\(r.assetLocalIdentifier)|\(r.type.rawValue)"
    }

    static func jobs(_ acao: PHAssetResourceUploadJob.Action) -> [PHAssetResourceUploadJob] {
        let resultado = PHAssetResourceUploadJob.fetchJobs(action: acao, options: nil)
        return (0..<resultado.count).map { resultado.object(at: $0) }
    }

    static func ehLimite(_ erro: Error) -> Bool {
        let e = erro as NSError
        return e.domain == PHPhotosErrorDomain && e.code == PHPhotosError.Code.limitExceeded.rawValue
    }
}

/// Quantos jobs o iOS tem em cada estado.
struct Contagem {
    var registrados = 0
    var pendentes = 0
    var enviados = 0
    var falhos = 0
    var cancelados = 0

    var emAndamento: Int { registrados + pendentes }

    static func atual() -> Contagem {
        var c = Contagem()
        var vistos = Set<String>()
        let acoes: [PHAssetResourceUploadJob.Action] = [.process, .acknowledge, .retry]
        for acao in acoes {
            for job in Envio.jobs(acao) where vistos.insert(job.localIdentifier).inserted {
                switch job.state {
                case .registered: c.registrados += 1
                case .pending: c.pendentes += 1
                case .succeeded: c.enviados += 1
                case .failed: c.falhos += 1
                case .cancelled: c.cancelados += 1
                @unknown default: break
                }
            }
        }
        return c
    }

    var dicionario: [String: Any] {
        ["registrados": registrados, "pendentes": pendentes, "enviados": enviados,
         "falhos": falhos, "cancelados": cancelados]
    }
}

/// Manda uma linha de registro para o receptor do notebook (POST /log).
enum Relato {
    static func requisicao(base: URL, origem: String, evento: String,
                           extras: [String: Any], espera: TimeInterval) -> URLRequest? {
        var corpo = extras
        corpo["origem"] = origem
        corpo["evento"] = evento
        corpo["hora_iphone"] = ISO8601DateFormatter().string(from: Date())
        guard JSONSerialization.isValidJSONObject(corpo),
              let dados = try? JSONSerialization.data(withJSONObject: corpo) else { return nil }
        var r = URLRequest(url: Envio.url(base: base, caminho: "/log"), timeoutInterval: espera)
        r.httpMethod = "POST"
        r.httpBody = dados
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return r
    }

    /// Versão que espera (para a extensão, que roda fora da fila principal).
    static func enviarEsperando(base: URL, origem: String, evento: String,
                                extras: [String: Any] = [:], espera: TimeInterval = 4) {
        guard let r = requisicao(base: base, origem: origem, evento: evento, extras: extras, espera: espera)
        else { return }
        let sinal = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: r) { _, _, _ in sinal.signal() }.resume()
        _ = sinal.wait(timeout: .now() + espera + 1)
    }

    static func enviar(base: URL, origem: String, evento: String,
                       extras: [String: Any] = [:]) async {
        guard let r = requisicao(base: base, origem: origem, evento: evento, extras: extras, espera: 5)
        else { return }
        _ = try? await URLSession.shared.data(for: r)
    }
}
