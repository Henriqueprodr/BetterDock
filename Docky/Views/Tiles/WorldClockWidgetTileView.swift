//
//  WorldClockWidgetTileView.swift
//  Docky
//
//  Configurable multi-timezone World Clock widget in Pic #1 & #2 styling.
//

import SwiftUI

struct WorldClockCity: Identifiable, Equatable {
    let identifier: String
    let label: String

    var id: String { identifier }
    var timeZone: TimeZone { TimeZone(identifier: identifier) ?? .current }

    static let defaults: [WorldClockCity] = [
        WorldClockCity(identifier: "America/New_York", label: "New York"),
        WorldClockCity(identifier: "Europe/London", label: "London"),
        WorldClockCity(identifier: "Asia/Tokyo", label: "Tokyo"),
        WorldClockCity(identifier: "America/Los_Angeles", label: "San Francisco"),
    ]

    static func parse(_ settings: WidgetSettings) -> [WorldClockCity] {
        guard let list = settings.stringList("timezones"), !list.isEmpty else {
            return defaults
        }
        let parsed = list.compactMap { entry -> WorldClockCity? in
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            let tzID = parts[0].trimmingCharacters(in: .whitespaces)
            guard TimeZone(identifier: tzID) != nil else { return nil }
            let label = parts.count > 1 && !parts[1].isEmpty
                ? parts[1]
                : (tzID.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? tzID)
            return WorldClockCity(identifier: tzID, label: label)
        }
        return parsed.isEmpty ? defaults : parsed
    }
}

struct WorldClockWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    private var cities: [WorldClockCity] {
        WorldClockCity.parse(tile.settings)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            GeometryReader { proxy in
                let layout = layout(in: proxy.size)

                ZStack {
                    if !isExpanded {
                        WidgetCardSurface(cornerRadius: cornerRadius, isWithinStack: isWithinStack)
                    }

                    collapsedContent(layout: layout, now: context.date)
                        .opacity(isExpandedPreviewOpen && isExpanded ? 0 : 1)

                    if isExpanded {
                        expandedContent(now: context.date)
                            .transition(
                                .opacity.animation(.easeInOut(duration: 0.22).delay(0.22))
                                    .combined(with: .scale).combined(with: .slide)
                            )
                    }
                }
                .animation(.easeInOut(duration: 0.22), value: isExpanded)
                .animation(.easeOut(duration: 0.12), value: isExpandedPreviewOpen)
            }
        }
        .opacity(isExpandedPreviewOpen && !isExpanded ? 0.5 : 1)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics, now: Date) -> some View {
        let primary = cities[0]
        switch renderedSpan {
        case .one:
            VStack(spacing: 2) {
                Text(shortCode(for: primary))
                    .font(.system(size: max(9, layout.detailFontSize * 0.85), weight: .bold))
                    .foregroundStyle(isDaytime(in: primary.timeZone, at: now) ? Color.orange : Color.indigo)
                Text(timeString(for: primary.timeZone, at: now))
                    .font(.system(size: layout.titleFontSize * 1.05, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                clockBadge(city: primary, size: layout.badgeSize, now: now)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: isWorkingHours(in: primary.timeZone, at: now) ? .green : .orange, size: 7)
                        Text(primary.label)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text("\(timeString(for: primary.timeZone, at: now)) · \(offsetText(for: primary.timeZone, at: now))")
                        .font(.system(size: layout.detailFontSize, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

        case .three, .four:
            HStack(spacing: layout.contentGap) {
                clockBadge(city: primary, size: layout.badgeSize, now: now)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: isWorkingHours(in: primary.timeZone, at: now) ? .green : .orange, size: 7)
                        Text("\(primary.label) · \(timeString(for: primary.timeZone, at: now))")
                            .font(.system(size: layout.titleFontSize, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }

                    if cities.count > 1 {
                        let secondary = cities[1]
                        Text("\(secondary.label) \(timeString(for: secondary.timeZone, at: now)) · \(offsetText(for: secondary.timeZone, at: now))")
                            .font(.system(size: layout.detailFontSize, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    } else {
                        Text(offsetText(for: primary.timeZone, at: now))
                            .font(.system(size: layout.detailFontSize, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func clockBadge(city: WorldClockCity, size: CGFloat, now: Date) -> some View {
        let day = isDaytime(in: city.timeZone, at: now)
        return WidgetInsetBadge(size: size) {
            VStack(spacing: 2) {
                Image(systemName: day ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: max(10, size * 0.30), weight: .semibold))
                    .foregroundStyle(day ? Color.orange : Color.indigo)
                Text(shortCode(for: city))
                    .font(.system(size: max(8, size * 0.22), weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(1)
            }
        }
    }

    private func expandedContent(now: Date) -> some View {
        WidgetPopoverShell(title: "World Clock", cornerRadius: cornerRadius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Local · \(timeString(for: .current, at: now))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(title: "Cities...") {
                        expansionActions.onOpenSettings?()
                    }
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(cities) { city in
                            HStack(spacing: 10) {
                                WidgetStatusDot(
                                    color: isWorkingHours(in: city.timeZone, at: now) ? .green : .orange,
                                    size: 7
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(city.label)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.95))
                                    Text(offsetText(for: city.timeZone, at: now))
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.white.opacity(0.55))
                                }
                                Spacer(minLength: 0)
                                Text(timeString(for: city.timeZone, at: now))
                                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.96))
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func timeString(for tz: TimeZone, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = tz
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    private func shortCode(for city: WorldClockCity) -> String {
        let words = city.label.split(separator: " ")
        if words.count >= 2 {
            return String(words.prefix(2).compactMap(\.first)).uppercased()
        }
        return String(city.label.prefix(3)).uppercased()
    }

    private func offsetText(for tz: TimeZone, at date: Date) -> String {
        let diffHours = Double(tz.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 3600.0
        var calendar = Calendar.current
        calendar.timeZone = tz
        let targetDay = calendar.startOfDay(for: date)
        let localDay = Calendar.current.startOfDay(for: date)
        let dayDiff = Calendar.current.dateComponents([.day], from: localDay, to: targetDay).day ?? 0
        let dayLabel = dayDiff == 0 ? "Today" : (dayDiff > 0 ? "Tomorrow" : "Yesterday")
        if diffHours == 0 { return dayLabel }
        let sign = diffHours > 0 ? "+" : ""
        let formatted = diffHours.truncatingRemainder(dividingBy: 1) == 0
            ? "\(sign)\(Int(diffHours))h"
            : String(format: "%@%.1fh", sign, diffHours)
        return "\(dayLabel) · \(formatted)"
    }

    private func isDaytime(in tz: TimeZone, at date: Date) -> Bool {
        var cal = Calendar.current
        cal.timeZone = tz
        let hour = cal.component(.hour, from: date)
        return (6..<19).contains(hour)
    }

    private func isWorkingHours(in tz: TimeZone, at date: Date) -> Bool {
        var cal = Calendar.current
        cal.timeZone = tz
        let hour = cal.component(.hour, from: date)
        return (9..<18).contains(hour)
    }

    private func layout(in size: CGSize) -> Metrics {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        let contentPadding = min(minSide * 0.12, 10)
        return Metrics(
            contentPadding: contentPadding,
            contentGap: min(minSide * 0.14, 12),
            badgeSize: min(max(minSide - contentPadding * 2, 28), 44),
            titleFontSize: min(minSide * 0.22, renderedSpan == .one ? 13 : 15) * textScale,
            detailFontSize: min(minSide * 0.18, 12.5) * textScale
        )
    }

    private struct Metrics {
        let contentPadding: CGFloat
        let contentGap: CGFloat
        let badgeSize: CGFloat
        let titleFontSize: CGFloat
        let detailFontSize: CGFloat
    }
}

struct WorldClockWidgetSettingsContent: View {
    let tileID: String
    @State private var selectedIDs: [String] = []
    @State private var search = ""

    private static let popularZones: [(id: String, name: String)] = [
        ("America/Los_Angeles", "San Francisco"),
        ("America/Denver", "Denver"),
        ("America/Chicago", "Chicago"),
        ("America/New_York", "New York"),
        ("America/Sao_Paulo", "São Paulo"),
        ("Europe/London", "London"),
        ("Europe/Paris", "Paris"),
        ("Europe/Berlin", "Berlin"),
        ("Asia/Dubai", "Dubai"),
        ("Asia/Kolkata", "Mumbai"),
        ("Asia/Singapore", "Singapore"),
        ("Asia/Tokyo", "Tokyo"),
        ("Australia/Sydney", "Sydney"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter cities or timezones…", text: $search)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(filteredZones, id: \.id) { zone in
                        Toggle(isOn: binding(for: zone)) {
                            Text("\(zone.name) (\(zone.id))")
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .frame(maxHeight: 200)
        }
        .onAppear {
            let stored = TileStore.shared.widgetSettings(tileID: tileID)?.stringList("timezones")
            selectedIDs = stored ?? WorldClockCity.defaults.map { "\($0.identifier)|\($0.label)" }
        }
    }

    private var filteredZones: [(id: String, name: String)] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Self.popularZones }
        let matched = Self.popularZones.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q)
        }
        if !matched.isEmpty { return matched }
        return TimeZone.knownTimeZoneIdentifiers
            .filter { $0.localizedCaseInsensitiveContains(q) }
            .prefix(20)
            .map { id in
                let label = id.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? id
                return (id: id, name: label)
            }
    }

    private func binding(for zone: (id: String, name: String)) -> Binding<Bool> {
        let token = "\(zone.id)|\(zone.name)"
        return Binding(
            get: { selectedIDs.contains(where: { $0.hasPrefix(zone.id + "|") || $0 == zone.id }) },
            set: { isOn in
                selectedIDs.removeAll { $0.hasPrefix(zone.id + "|") || $0 == zone.id }
                if isOn { selectedIDs.append(token) }
                TileStore.shared.setWidgetSetting(
                    tileID: tileID,
                    key: "timezones",
                    value: selectedIDs.isEmpty ? nil : .stringList(selectedIDs)
                )
            }
        )
    }
}
