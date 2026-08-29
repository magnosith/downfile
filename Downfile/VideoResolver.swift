//
//  VideoResolver.swift
//  Downfile
//
//  Created by Mauro Magno on 5/22/26.
//

import Foundation

struct ResolvedVideo: Identifiable {
    let id = UUID()
    let title: String
    let sourceURL: URL
    let options: [VideoOption]
}

struct VideoOption: Identifiable, Hashable {
    let id = UUID()
    let label: String
    let detail: String
    let fileExtension: String
    let source: VideoOptionSource
}

enum VideoOptionSource: Hashable {
    case direct(URL)
    case backend(baseURL: URL, pageURL: URL, formatID: String)
}

enum VideoResolver {
    static func resolve(_ rawLink: String, backendBaseURL: String) async throws -> ResolvedVideo {
        let trimmedLink = rawLink.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: trimmedLink), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw ResolverError.invalidURL
        }

        if let directVideo = try? resolveDirectVideo(url) {
            return directVideo
        }

        return try await resolveWithBackend(sourceURL: url, backendBaseURL: backendBaseURL)
    }

    private static func resolveDirectVideo(_ url: URL) throws -> ResolvedVideo {
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let videoExtensions = ["mp4", "mov", "m4v", "webm"]

        guard videoExtensions.contains(ext) else {
            throw ResolverError.unsupportedDirectFile
        }

        let filename = url.deletingPathExtension().lastPathComponent
        let title = filename.isEmpty ? "Video" : filename
        let option = VideoOption(
            label: "Original",
            detail: "Arquivo \(ext.uppercased()) direto",
            fileExtension: ext,
            source: .direct(url)
        )

        return ResolvedVideo(title: title, sourceURL: url, options: [option])
    }

    private static func resolveWithBackend(sourceURL: URL, backendBaseURL: String) async throws -> ResolvedVideo {
        let baseURL = try normalizedBaseURL(backendBaseURL)
        let infoURL = endpoint(baseURL: baseURL, path: "info")

        var request = URLRequest(url: infoURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(BackendInfoRequest(url: sourceURL.absoluteString))

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ResolverError.backendRequestFailed("Resposta invalida do backend.")
        }

        guard 200..<300 ~= httpResponse.statusCode else {
            let message = (try? JSONDecoder().decode(BackendError.self, from: data).error) ?? "HTTP \(httpResponse.statusCode)"
            throw ResolverError.backendRequestFailed(message)
        }

        let backendInfo = try JSONDecoder().decode(BackendInfoResponse.self, from: data)
        let options = backendInfo.formats.map { format in
            VideoOption(
                label: format.label,
                detail: format.detailText,
                fileExtension: format.ext ?? "mp4",
                source: .backend(baseURL: baseURL, pageURL: sourceURL, formatID: format.formatID)
            )
        }

        guard !options.isEmpty else {
            throw ResolverError.emptyBackendResponse
        }

        return ResolvedVideo(
            title: backendInfo.title.isEmpty ? sourceURL.host ?? "Video" : backendInfo.title,
            sourceURL: sourceURL,
            options: options
        )
    }

    private static func normalizedBaseURL(_ rawValue: String) throws -> URL {
        let trimmedValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedValue.isEmpty else {
            throw ResolverError.missingBackendBaseURL
        }

        guard let url = URL(string: trimmedValue), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw ResolverError.invalidBackendBaseURL
        }

        if url.lastPathComponent == "info" || url.lastPathComponent == "resolve" {
            return url.deletingLastPathComponent()
        }

        return url
    }

    static func endpoint(baseURL: URL, path: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let basePath = components?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        components?.path = "/" + ([basePath, path].filter { !$0.isEmpty }.joined(separator: "/"))
        return components?.url ?? baseURL.appendingPathComponent(path)
    }
}

enum ResolverError: LocalizedError {
    case invalidURL
    case unsupportedDirectFile
    case missingBackendBaseURL
    case invalidBackendBaseURL
    case backendRequestFailed(String)
    case emptyBackendResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Cole uma URL valida iniciando com http ou https."
        case .unsupportedDirectFile:
            "Este link nao parece apontar direto para um arquivo de video."
        case .missingBackendBaseURL:
            "Configure a URL base do backend. Exemplo: http://127.0.0.1:8080"
        case .invalidBackendBaseURL:
            "A URL do backend precisa iniciar com http ou https."
        case .backendRequestFailed(let message):
            "Backend falhou: \(message)"
        case .emptyBackendResponse:
            "O backend nao retornou nenhuma qualidade disponivel."
        }
    }
}

private struct BackendInfoRequest: Encodable {
    let url: String
}

private struct BackendInfoResponse: Decodable {
    let title: String
    let thumbnail: String?
    let formats: [BackendFormat]
}

private struct BackendFormat: Decodable {
    let label: String
    let formatID: String
    let height: Int?
    let ext: String?
    let filesize: Int?

    enum CodingKeys: String, CodingKey {
        case label
        case formatID = "format_id"
        case height
        case ext
        case filesize
    }

    var detailText: String {
        var details = [String]()
        details.append((ext ?? "mp4").uppercased())

        if let filesize, filesize > 0 {
            details.append(ByteCountFormatter.string(fromByteCount: Int64(filesize), countStyle: .file))
        }

        return details.joined(separator: " - ")
    }
}

private struct BackendError: Decodable {
    let error: String
}
