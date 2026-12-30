import Foundation

// MARK: - DTO от Sideloom Helper (локальный HTTP API на ПК)

struct HelperStatus: Decodable, Equatable {
    let name: String
    let version: String
    let device: HelperDevice?
    let wireguard: HelperWireGuardInfo?
}

struct HelperDevice: Decodable, Equatable {
    let name: String
    let udid: String
    let version: String
}

struct HelperWireGuardInfo: Decodable, Equatable {
    let serverPublicKey: String
    let endpoint: String
    let port: Int?
    let serverConfigPath: String?
    let wireguardInstalled: Bool?
}

struct HelperJob: Decodable {
    let id: String
    let state: String
    let stage: String?
    let message: String
    let progress: Double
    let error: String?
    let prompt: HelperPromptDTO?

    func actionPrompt() -> ActionPrompt? {
        guard let prompt else { return nil }
        switch prompt.type {
        case "two_factor":
            let numbers = (prompt.numbers ?? []).map {
                TrustedNumberOption(id: $0.id, title: $0.title, pushMode: $0.pushMode ?? "")
            }
            return .twoFactor(
                TwoFactorPrompt(
                    unknown: prompt.unknown ?? false,
                    sms: prompt.sms ?? false,
                    lastError: prompt.lastError,
                    numbers: numbers
                )
            )
        case "certificates":
            let certificates = (prompt.certificates ?? []).map {
                CertificatePrompt(
                    serial: $0.serial,
                    machineName: $0.machineName,
                    expirationDate: $0.expirationDate
                )
            }
            return .certificates(certificates)
        default:
            return nil
        }
    }
}

struct HelperPromptDTO: Decodable {
    let type: String
    let unknown: Bool?
    let sms: Bool?
    let selectedNumberId: Int?
    let lastError: String?
    let numbers: [HelperNumberDTO]?
    let certificates: [HelperCertificateDTO]?
}

struct HelperNumberDTO: Decodable {
    let id: Int
    let title: String
    let pushMode: String?
}

struct HelperCertificateDTO: Decodable {
    let serial: String
    let machineName: String
    let expirationDate: String?
}

private struct StartInstallResponse: Decodable {
    let jobId: String
}

private struct ServerErrorResponse: Decodable {
    let error: String
}

// MARK: - Ошибки

enum HelperError: LocalizedError {
    case badURL
    case server(String)
    case invalidResponse(String)
    case transport(String)
    case local(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "Укажите адрес помощника, например http://192.168.1.50:8787"
        case .server(let message):
            return message
        case .invalidResponse(let message):
            return message
        case .transport(let message):
            return message
        case .local(let message):
            return message
        }
    }
}

// MARK: - Клиент

enum HelperClient {
    private static let decoder = JSONDecoder()

    /// Приводит адрес из поля настроек к базовому URL и проверяет его.
    static func normalizeBaseURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "http://" + text
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let url = components.url else {
            return nil
        }
        return url
    }

    private static func url(base: URL, _ path: String) -> URL {
        var url = base
        for component in path.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        return url
    }

    private static func transportError(_ error: Error) -> HelperError {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return .transport("Превышено время ожидания ответа помощника.")
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost:
                return .transport("Не удалось связаться с помощником. Проверьте адрес, Wi‑Fi и что Sideloom Helper запущен на компьютере.")
            default:
                return .transport("Сеть недоступна: \(urlError.localizedDescription)")
            }
        }
        return .transport("Сеть недоступна: \(error.localizedDescription)")
    }

    private static func decode<T: Decodable>(_ type: T.Type, data: Data, response: URLResponse) throws -> T {
        guard let http = response as? HTTPURLResponse else {
            throw HelperError.invalidResponse("Помощник вернул неожиданный ответ.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let serverError = try? decoder.decode(ServerErrorResponse.self, from: data) {
                throw HelperError.server(serverError.error)
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            throw HelperError.server(text.isEmpty ? "Помощник ответил ошибкой \(http.statusCode)." : text)
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw HelperError.invalidResponse("Не удалось разобрать ответ помощника.")
        }
    }

    private static func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return try decode(T.self, data: data, response: response)
        } catch let error as HelperError {
            throw error
        } catch {
            throw transportError(error)
        }
    }

    private static func sendNoContent(_ request: URLRequest) async throws {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            _ = try decode(EmptyResponse.self, data: data, response: response)
        } catch let error as HelperError {
            if case .invalidResponse = error {
                return
            }
            throw error
        } catch {
            throw transportError(error)
        }
    }

    private struct EmptyResponse: Decodable {}

    // MARK: Статус

    static func status(base: URL) async throws -> HelperStatus {
        var request = URLRequest(url: url(base: base, "api/status"))
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        return try await send(request)
    }

    // MARK: Установка

    static func startInstall(
        base: URL,
        ipaURL: URL,
        email: String,
        password: String,
        anisetteServer: String?
    ) async throws -> String {
        var request = URLRequest(url: url(base: base, "api/install"))
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(Data(email.utf8).base64EncodedString(), forHTTPHeaderField: "X-Sideloom-Email")
        request.setValue(Data(password.utf8).base64EncodedString(), forHTTPHeaderField: "X-Sideloom-Password")
        if let anisetteServer, !anisetteServer.isEmpty {
            request.setValue(Data(anisetteServer.utf8).base64EncodedString(), forHTTPHeaderField: "X-Sideloom-Anisette")
        }

        do {
            let (data, response) = try await URLSession.shared.upload(for: request, fromFile: ipaURL)
            let result = try decode(StartInstallResponse.self, data: data, response: response)
            return result.jobId
        } catch let error as HelperError {
            throw error
        } catch {
            throw transportError(error)
        }
    }

    static func installSigned(base: URL, ipaURL: URL) async throws -> String {
        var request = URLRequest(url: url(base: base, "api/install-signed"))
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")

        do {
            let (data, response) = try await URLSession.shared.upload(for: request, fromFile: ipaURL)
            let result = try decode(StartInstallResponse.self, data: data, response: response)
            return result.jobId
        } catch let error as HelperError {
            throw error
        } catch {
            throw transportError(error)
        }
    }

    static func job(base: URL, jobID: String) async throws -> HelperJob {
        var request = URLRequest(url: url(base: base, "api/jobs/\(jobID)"))
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        return try await send(request)
    }

    static func submitTwoFactor(
        base: URL,
        jobID: String,
        action: String,
        code: String? = nil,
        numberID: Int? = nil
    ) async throws {
        var payload: [String: Any] = ["action": action]
        if let code { payload["code"] = code }
        if let numberID { payload["numberId"] = numberID }
        let request = try makeJSONRequest(
            url: url(base: base, "api/jobs/\(jobID)/2fa"),
            payload: payload
        )
        try await sendNoContent(request)
    }

    static func submitCertificates(base: URL, jobID: String, serials: [String]) async throws {
        let request = try makeJSONRequest(
            url: url(base: base, "api/jobs/\(jobID)/certs"),
            payload: ["serials": serials]
        )
        try await sendNoContent(request)
    }

    static func abortJob(base: URL, jobID: String) async throws {
        var request = URLRequest(url: url(base: base, "api/jobs/\(jobID)/abort"))
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        try await sendNoContent(request)
    }

    // MARK: WireGuard

    static func registerWireGuard(
        base: URL,
        publicKey: String,
        presharedKey: String,
        deviceName: String
    ) async throws -> HelperWireGuardInfo {
        let request = try makeJSONRequest(
            url: url(base: base, "api/wireguard/peer"),
            payload: [
                "publicKey": publicKey,
                "presharedKey": presharedKey,
                "deviceName": deviceName
            ]
        )
        return try await send(request)
    }

    private static func makeJSONRequest(url: URL, payload: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        } catch {
            throw HelperError.local("Не удалось подготовить запрос к помощнику.")
        }
        return request
    }
}
