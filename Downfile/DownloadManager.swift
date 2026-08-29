//
//  DownloadManager.swift
//  Downfile
//
//  Created by Mauro Magno on 5/22/26.
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class DownloadManager: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []

    func download(title: String, option: VideoOption) {
        let item = DownloadItem(title: title, option: option)
        items.insert(item, at: 0)

        Task { [weak self] in
            await self?.performDownload(itemID: item.id, title: title, option: option)
        }
    }

    nonisolated private func performDownload(itemID: UUID, title: String, option: VideoOption) async {
        do {
            await update(itemID) { $0.status = .downloading }

            let downloadURL = try await resolveDownloadURL(itemID: itemID, option: option)
            try await downloadFile(itemID: itemID, title: title, option: option, from: downloadURL)
        } catch {
            await update(itemID) {
                $0.status = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated private func resolveDownloadURL(itemID: UUID, option: VideoOption) async throws -> URL {
        switch option.source {
        case .direct(let url):
            return url
        case .backend(let baseURL, let pageURL, let formatID):
            let jobID = try await createBackendJob(baseURL: baseURL, pageURL: pageURL, formatID: formatID)
            try await waitForBackendJob(itemID: itemID, baseURL: baseURL, jobID: jobID)
            return VideoResolver.endpoint(baseURL: baseURL, path: "file/\(jobID)")
        }
    }

    nonisolated private func downloadFile(itemID: UUID, title: String, option: VideoOption, from url: URL) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        let expectedBytes = response.expectedContentLength
        let destinationURL = try makeDestinationURL(title: title, fileExtension: option.fileExtension)
        _ = FileManager.default.createFile(atPath: destinationURL.path, contents: nil)

        let fileHandle = try FileHandle(forWritingTo: destinationURL)
        defer {
            try? fileHandle.close()
        }

        var receivedBytes: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)

        for try await byte in bytes {
            buffer.append(byte)
            receivedBytes += 1

            if buffer.count >= 64 * 1024 {
                try fileHandle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }

            if expectedBytes > 0, receivedBytes % 32_768 == 0 {
                let progress = Double(receivedBytes) / Double(expectedBytes)
                await update(itemID) { $0.progress = min(0.75 + (progress * 0.24), 0.99) }
            }
        }

        if !buffer.isEmpty {
            try fileHandle.write(contentsOf: buffer)
        }

        await update(itemID) {
            $0.progress = 1
            $0.status = .finished
            $0.localURL = destinationURL
        }
    }

    nonisolated private func createBackendJob(baseURL: URL, pageURL: URL, formatID: String) async throws -> String {
        let downloadURL = VideoResolver.endpoint(baseURL: baseURL, path: "download")
        var request = URLRequest(url: downloadURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(BackendDownloadRequest(url: pageURL.absoluteString, formatID: formatID))

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse, 200..<300 ~= httpResponse.statusCode else {
            let message = (try? JSONDecoder().decode(BackendError.self, from: data).error) ?? "Nao foi possivel iniciar o download no backend."
            throw DownloadError.backend(message)
        }

        let startedJob = try JSONDecoder().decode(BackendDownloadResponse.self, from: data)
        return startedJob.jobID
    }

    nonisolated private func waitForBackendJob(itemID: UUID, baseURL: URL, jobID: String) async throws {
        let statusURL = VideoResolver.endpoint(baseURL: baseURL, path: "status/\(jobID)")

        while true {
            let (data, response) = try await URLSession.shared.data(from: statusURL)

            guard let httpResponse = response as? HTTPURLResponse, 200..<300 ~= httpResponse.statusCode else {
                let message = (try? JSONDecoder().decode(BackendError.self, from: data).error) ?? "Nao foi possivel consultar o status do backend."
                throw DownloadError.backend(message)
            }

            let status = try JSONDecoder().decode(BackendJobStatus.self, from: data)
            let progress = min(max(status.progress / 100, 0), 1)
            await update(itemID) {
                $0.progress = min(progress * 0.75, 0.75)
            }

            switch status.status {
            case "done":
                await update(itemID) { $0.progress = 0.75 }
                return
            case "error":
                throw DownloadError.backend(status.error ?? "Erro no download do backend.")
            default:
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func update(_ id: UUID, mutate: (inout DownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[index])
    }

    nonisolated private func makeDestinationURL(title: String, fileExtension: String) throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        let cleanTitle = title
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")

        let baseName = cleanTitle.isEmpty ? "video" : cleanTitle
        var candidate = documentsURL.appendingPathComponent("\(baseName).\(fileExtension)")
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = documentsURL.appendingPathComponent("\(baseName)-\(suffix).\(fileExtension)")
            suffix += 1
        }

        return candidate
    }
}

private struct BackendDownloadRequest: Encodable {
    let url: String
    let formatID: String

    enum CodingKeys: String, CodingKey {
        case url
        case formatID = "format_id"
    }
}

private struct BackendDownloadResponse: Decodable {
    let jobID: String

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
    }
}

private struct BackendJobStatus: Decodable {
    let status: String
    let progress: Double
    let filename: String?
    let error: String?
}

private struct BackendError: Decodable {
    let error: String
}

private enum DownloadError: LocalizedError {
    case backend(String)

    var errorDescription: String? {
        switch self {
        case .backend(let message):
            message
        }
    }
}

struct DownloadItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let option: VideoOption
    var progress: Double
    var status: DownloadStatus
    var localURL: URL?

    init(title: String, option: VideoOption) {
        self.id = UUID()
        self.title = title
        self.option = option
        self.progress = 0
        self.status = .queued
    }

    var subtitle: String {
        switch status {
        case .queued:
            "\(option.label) aguardando"
        case .downloading:
            "\(option.label) \(Int(progress * 100))%"
        case .finished:
            "Salvo em Arquivos"
        case .failed(let message):
            "Falhou: \(message)"
        }
    }
}

enum DownloadStatus: Equatable {
    case queued
    case downloading
    case finished
    case failed(String)

    var symbolName: String {
        switch self {
        case .queued:
            "clock"
        case .downloading:
            "arrow.down.circle"
        case .finished:
            "checkmark.circle.fill"
        case .failed:
            "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .queued:
            .secondary
        case .downloading:
            .accentColor
        case .finished:
            .green
        case .failed:
            .red
        }
    }
}
