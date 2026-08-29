//
//  SupportedPlatform.swift
//  Downfile
//
//  Created by Mauro Magno on 5/22/26.
//

import SwiftUI

enum SupportedPlatform {
    case directVideo
    case youtube
    case facebook
    case instagram
    case x
    case unknown

    static func detect(from link: String) -> SupportedPlatform {
        guard let host = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else {
            return .unknown
        }

        if host.contains("youtube.com") || host.contains("youtu.be") {
            return .youtube
        }

        if host.contains("facebook.com") || host.contains("fb.watch") {
            return .facebook
        }

        if host.contains("instagram.com") {
            return .instagram
        }

        if host.contains("twitter.com") || host.contains("x.com") {
            return .x
        }

        return .directVideo
    }

    var displayName: String {
        switch self {
        case .directVideo:
            "Link direto"
        case .youtube:
            "YouTube"
        case .facebook:
            "Facebook"
        case .instagram:
            "Instagram"
        case .x:
            "X / Twitter"
        case .unknown:
            "Novo download"
        }
    }

    var helperText: String {
        switch self {
        case .directVideo:
            "Baixa arquivos de video acessiveis por URL."
        case .youtube, .facebook, .instagram, .x:
            "Use um resolvedor autorizado para obter URLs de midia."
        case .unknown:
            "Cole uma URL valida para continuar."
        }
    }

    var symbolName: String {
        switch self {
        case .directVideo:
            "link"
        case .youtube:
            "play.rectangle.fill"
        case .facebook:
            "f.circle.fill"
        case .instagram:
            "camera.fill"
        case .x:
            "xmark"
        case .unknown:
            "arrow.down.circle"
        }
    }

    var tint: Color {
        switch self {
        case .directVideo:
            .teal
        case .youtube:
            .red
        case .facebook:
            .blue
        case .instagram:
            .pink
        case .x:
            .black
        case .unknown:
            .gray
        }
    }
}
