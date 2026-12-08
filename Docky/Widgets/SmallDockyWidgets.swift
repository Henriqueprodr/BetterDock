//
//  SmallDockyWidgets.swift
//  Docky
//
//  Focus timer ring and web-link tiles.
//

import AppKit
import SwiftUI

struct FocusTimerWidgetView: View {
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan

    @Bindable private var store = ModeStore.shared

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * 0.78
            let tint = Color(hex: store.activeMode?.color) ?? .accentColor
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.15), lineWidth: side * 0.09)
                        if let session = store.focusSession {
                            Circle()
                                .trim(from: 0, to: 1 - session.progress(at: context.date))
                                .stroke(tint, style: StrokeStyle(lineWidth: side * 0.09, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text(Self.format(session.remaining(at: context.date)))
                                .font(.system(size: side * 0.24, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: side * 0.3, weight: .bold))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .frame(width: side, height: side)

                    if renderedSpan != .one {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.activeMode?.name ?? String(localized: "Focus"))
                                .font(.system(size: side * 0.2, weight: .semibold))
                            Text(store.focusSession == nil ? String(localized: "Tap to start") : String(localized: "Tap to stop"))
                                .font(.system(size: side * 0.16))
                                .opacity(0.7)
                        }
                        .foregroundStyle(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    WidgetCardSurface(cornerRadius: cornerRadius, isWithinStack: false)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return total >= 3600 ? "\(total / 3600)h" : (total >= 60 ? "\(total / 60)m" : "\(total)s")
    }
}

enum WebLinkWidget {
    static func url(from settings: WidgetSettings) -> URL? {
        guard var text = settings["url"]?.stringValue?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://\(text)" }
        return URL(string: text)
    }
}

/// Favicons are fetched once and cached on disk.
final class FaviconCache {
    static let shared = FaviconCache()

    private let memory = NSCache<NSString, NSImage>()
    private var inFlight: Set<String> = []
    private let directory = AppIdentity.supportDirectoryURL.appendingPathComponent("cache/favicons", isDirectory: true)

    private init() {
        memory.countLimit = 64
    }

    func image(for host: String, completion: @escaping (NSImage?) -> Void) {
        if let cached = memory.object(forKey: host as NSString) {
            completion(cached)
            return
        }
        let file = directory.appendingPathComponent("\(host).png")
        if let image = NSImage(contentsOf: file) {
            memory.setObject(image, forKey: host as NSString)
            completion(image)
            return
        }
        guard !inFlight.contains(host),
              let url = URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=128")
        else {
            completion(nil)
            return
        }
        inFlight.insert(host)
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(host)
                guard let data, let image = NSImage(data: data), image.size.width >= 16 else {
                    completion(nil)
                    return
                }
                try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                self.memory.setObject(image, forKey: host as NSString)
                completion(image)
            }
        }.resume()
    }
}

struct WebLinkWidgetView: View {
    let settings: WidgetSettings
    let cornerRadius: CGFloat

    @State private var favicon: NSImage?

    private var url: URL? { WebLinkWidget.url(from: settings) }
    private var host: String { url?.host?.replacingOccurrences(of: "www.", with: "") ?? "" }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                    .fill(.white)
                    .overlay {
                        if let favicon {
                            Image(nsImage: favicon)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .padding(side * 0.2)
                        } else {
                            Text(String(host.prefix(1)).uppercased())
                                .font(.system(size: side * 0.42, weight: .bold, design: .rounded))
                                .foregroundStyle(.black.opacity(0.7))
                        }
                    }
                    .frame(width: side * 0.84, height: side * 0.84)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Image(systemName: "globe")
                    .font(.system(size: side * 0.16, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.75))
                    .frame(width: side * 0.3, height: side * 0.3)
                    .background(Circle().fill(.white))
                    .overlay(Circle().stroke(.black.opacity(0.1), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                    .offset(x: -side * 0.02, y: -side * 0.02)
            }
        }
        .help(settings["title"]?.stringValue ?? host)
        .onAppear(perform: loadFavicon)
        .onChange(of: host) { _ in loadFavicon() }
    }

    private func loadFavicon() {
        guard !host.isEmpty else { return }
        FaviconCache.shared.image(for: host) { favicon = $0 }
    }
}
