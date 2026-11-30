//
//  TemplatesSettingsView.swift
//  Docky
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TemplatesSettingsView: View {
    @Bindable private var store = TemplateStore.shared
    @State private var confirming: DockTemplate?
    @State private var errorMessage: String?
    @State private var newTemplateName = ""

    private let columns = [GridItem(.adaptive(minimum: 210), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Pick a starting point. Everything a template changes can still be tweaked afterwards, and Undo puts back exactly what you had.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Undo Last Template") { store.undo() }
                        .disabled(store.undoStack.isEmpty)
                }

                section("Built-in", templates: BuiltInTemplates.all)
                if !store.userTemplates.isEmpty {
                    section("Saved", templates: store.userTemplates)
                }

                GroupBox("Save the current dock as a template") {
                    HStack {
                        TextField("Name", text: $newTemplateName)
                        Button("Save") {
                            do {
                                try store.saveCurrent(name: newTemplateName)
                                newTemplateName = ""
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                        .disabled(newTemplateName.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Import…", action: importTemplate)
                        Button("Reveal Folder") {
                            try? FileManager.default.createDirectory(at: TemplateStore.directoryURL, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([TemplateStore.directoryURL])
                        }
                    }
                    .padding(6)
                }

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .confirmationDialog(
            "Apply \(confirming?.name ?? "")?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { template in
            Button("Apply Everything") { apply(template, .everything) }
            if template.recipe != nil || template.pinnedItems != nil {
                Button("Apply Look Only (keep my apps)") { apply(template, .appearance) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { template in
            Text(template.summary ?? "")
        }
    }

    private func section(_ title: String, templates: [DockTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(templates) { template in
                    TemplateCard(
                        template: template,
                        isCurrent: store.lastAppliedID == template.id,
                        onApply: { confirming = template },
                        onDelete: store.isBuiltIn(template.id) ? nil : { store.delete(id: template.id) },
                        onExport: { export(template) }
                    )
                }
            }
        }
    }

    private func apply(_ template: DockTemplate, _ scope: DockTemplate.ApplyScope) {
        do {
            try store.apply(template, scope: scope)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.importTemplate(from: url) } catch { errorMessage = error.localizedDescription }
    }

    private func export(_ template: DockTemplate) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(template.id).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.export(id: template.id, to: url) } catch { errorMessage = error.localizedDescription }
    }
}

private struct TemplateCard: View {
    let template: DockTemplate
    let isCurrent: Bool
    let onApply: () -> Void
    let onDelete: (() -> Void)?
    let onExport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TemplatePreview(template: template)
                .frame(height: 54)
            HStack(spacing: 6) {
                Image(systemName: template.symbol ?? "rectangle.3.group")
                Text(template.name).font(.headline)
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            Text(template.summary ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
            HStack {
                Button("Apply", action: onApply)
                    .buttonStyle(.borderedProminent)
                Spacer()
                Menu {
                    Button("Export…", action: onExport)
                    if let onDelete {
                        Button("Delete", role: .destructive, action: onDelete)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.4)))
    }
}

/// A tiny drawing of the dock a template produces: chrome color, corner
/// radius, a mode switcher if the recipe has one, and icon placeholders.
private struct TemplatePreview: View {
    let template: DockTemplate

    var body: some View {
        let settings = template.settings ?? [:]
        let tint = Color(hex: settings["tintColor"]?.stringValue) ?? Color(white: 0.2)
        let opacity = settings["tintOpacity"]?.doubleValue ?? 0.3
        let radius = min(CGFloat(settings["cornerRadius"]?.doubleValue ?? 16) / 2.2, 20)
        let vertical = settings["position"]?.stringValue == "left" || settings["position"]?.stringValue == "right"
        let recipe = template.recipe ?? []
        let hasModes = recipe.contains("modeSwitcher")
        let iconCount = vertical ? 4 : (hasModes ? 5 : 7)

        ZStack {
            LinearGradient(colors: [Color(red: 0.42, green: 0.25, blue: 0.2), Color(red: 0.75, green: 0.45, blue: 0.22)], startPoint: .leading, endPoint: .trailing)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            let layout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                if hasModes {
                    Capsule().fill(Color(red: 0.79, green: 0.54, blue: 0.18)).frame(width: 26, height: 12)
                    Circle().fill(.white.opacity(0.2)).frame(width: 12, height: 12)
                    Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 12)
                }
                if template.themeID == "windows" {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 10)).foregroundStyle(.white)
                }
                ForEach(0..<iconCount, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hue: Double(index) / Double(iconCount), saturation: 0.45, brightness: 0.95))
                        .frame(width: 12, height: 12)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: radius).fill(tint.opacity(max(0.15, opacity))))
            .frame(maxHeight: .infinity, alignment: vertical ? .center : .bottom)
            .frame(maxWidth: .infinity, alignment: vertical ? .leading : .center)
            .padding(6)
        }
    }
}
