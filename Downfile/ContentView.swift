//
//  ContentView.swift
//  Downfile
//
//  Created by Mauro Magno on 5/21/26.
//

import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var manager = DownloadManager()
    @AppStorage("backendBaseURL") private var backendBaseURL = "http://127.0.0.1:8080"
    @State private var pastedLink = ""
    @State private var selectedOption: VideoOption?
    @State private var resolvedVideo: ResolvedVideo?
    @State private var statusMessage: String?
    @State private var isResolving = false
    @State private var showResolverSettings = false
    @State private var sharedFile: DownloadedFile?

    private var detectedPlatform: SupportedPlatform {
        SupportedPlatform.detect(from: pastedLink)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    inputSection
                    resolverSection
                    optionSection
                    downloadsSection
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Downfile")
            .sheet(item: $sharedFile) { file in
                ShareSheet(items: [file.url])
            }
        }
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: detectedPlatform.symbolName)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(detectedPlatform.tint, in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(detectedPlatform.displayName)
                        .font(.headline)
                    Text(detectedPlatform.helperText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            TextField("Cole o link do video aqui", text: $pastedLink, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .lineLimit(2...4)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: pastedLink) { _, _ in
                    resolvedVideo = nil
                    selectedOption = nil
                    statusMessage = nil
                }
                .onSubmit {
                    Task { await resolveLink(autoStartWhenSingleOption: true) }
                }

            HStack(spacing: 12) {
                Button {
                    Task { await resolveLink(autoStartWhenSingleOption: false) }
                } label: {
                    Label(isResolving ? "Verificando" : "Verificar / baixar", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isResolving || pastedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    pasteFromClipboard()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .frame(width: 42)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Colar link")
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sectionPanel()
    }

    private var resolverSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation {
                    showResolverSettings.toggle()
                }
            } label: {
                HStack {
                    Label("Backend", systemImage: "server.rack")
                    Spacer()
                    Image(systemName: showResolverSettings ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                }
            }
            .buttonStyle(.plain)

            if showResolverSettings {
                TextField("http://127.0.0.1:8080", text: $backendBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))

                Text("O app usa POST /info para qualidades, POST /download para iniciar, /status para progresso e /file para baixar o MP4 final.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sectionPanel()
    }

    @ViewBuilder
    private var optionSection: some View {
        if let resolvedVideo {
            VStack(alignment: .leading, spacing: 14) {
                Text("Qualidade")
                    .font(.headline)

                ForEach(resolvedVideo.options) { option in
                    Button {
                        selectedOption = option
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.label)
                                    .font(.body.weight(.semibold))
                                Text(option.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selectedOption == option ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedOption == option ? Color.accentColor : .secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                }

                Button {
                    startDownload(resolvedVideo)
                } label: {
                    Label("Baixar video", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedOption == nil)
            }
            .sectionPanel()
        }
    }

    private var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Downloads")
                    .font(.headline)
                Spacer()
                Text("\(manager.items.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if manager.items.isEmpty {
                ContentUnavailableView(
                    "Nenhum download",
                    systemImage: "tray",
                    description: Text("Cole um link, busque as qualidades e baixe pelo backend local.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                ForEach(manager.items) { item in
                    DownloadRow(item: item) {
                        if let localURL = item.localURL {
                            sharedFile = DownloadedFile(url: localURL)
                        }
                    }
                }
            }
        }
        .sectionPanel()
    }

    private func resolveLink(autoStartWhenSingleOption: Bool) async {
        isResolving = true
        statusMessage = nil
        defer { isResolving = false }

        do {
            let video = try await VideoResolver.resolve(pastedLink, backendBaseURL: backendBaseURL)
            resolvedVideo = video
            selectedOption = video.options.first

            if autoStartWhenSingleOption, video.options.count == 1 {
                manager.download(title: video.title, option: video.options[0])
                statusMessage = "Download iniciado."
            } else {
                statusMessage = "Escolha uma qualidade disponivel para baixar."
            }
        } catch {
            resolvedVideo = nil
            selectedOption = nil
            statusMessage = error.localizedDescription
        }
    }

    private func startDownload(_ video: ResolvedVideo) {
        guard let option = selectedOption else { return }
        statusMessage = "Download iniciado."
        manager.download(title: video.title, option: option)
    }

    private func pasteFromClipboard() {
        if let string = UIPasteboard.general.string {
            pastedLink = string
            Task { await resolveLink(autoStartWhenSingleOption: true) }
        }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let share: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.status.symbolName)
                    .foregroundStyle(item.status.tint)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                    Text(item.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if item.status == .finished {
                    Button(action: share) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Compartilhar arquivo")
                }
            }

            ProgressView(value: item.progress)
                .opacity(item.status == .downloading ? 1 : 0.35)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension View {
    func sectionPanel() -> some View {
        self
            .padding(16)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}
