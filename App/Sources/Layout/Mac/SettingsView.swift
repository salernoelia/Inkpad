#if os(macOS)
import AppKit
import InkModel
import SwiftUI

/// The app's settings, under ⌘,. What belongs to one drawing is in its Document Settings.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("New Drawings", systemImage: "doc.badge.plus") { NewDrawingSettings() }
        }
        .frame(width: 460)
    }
}

/// Light, dark, or whatever the Mac is in.
enum AppAppearance: String, CaseIterable {
    case system, light, dark

    static let key = "appearance"

    @MainActor static func apply(_ appearance: AppAppearance? = nil) {
        let chosen = appearance ?? UserDefaults.standard.string(forKey: key).flatMap(AppAppearance.init) ?? .system
        NSApp.appearance = switch chosen {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @AppStorage(Preferences.showsActionBar) private var showsActionBar = true
    @AppStorage(WelcomeScene.showsAtLaunch) private var showsWelcome = true

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag(AppAppearance.system)
                Text("Light").tag(AppAppearance.light)
                Text("Dark").tag(AppAppearance.dark)
            }
            .onChange(of: appearance) { AppAppearance.apply(appearance) }
            Toggle("Show welcome window when LibrePath opens", isOn: $showsWelcome)
            Toggle("Show actions beside the selection", isOn: $showsActionBar)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NewDrawingSettings: View {
    @AppStorage(Preferences.asksForPage) private var asks = true
    @AppStorage(Preferences.rulers) private var rulers = false
    @AppStorage(Preferences.grid) private var grid = false
    @AppStorage(Preferences.snapPoints) private var snapPoints = false
    @AppStorage(Preferences.snapEdges) private var snapEdges = false
    @AppStorage(Preferences.snapGrid) private var snapGrid = false
    @AppStorage(Preferences.dynamicGuides) private var dynamicGuides = false

    var body: some View {
        Form {
            Section("Page") {
                Toggle("Ask for the size every time", isOn: $asks)
                PageFields()
            }
            Section("Show") {
                Toggle("Rulers", isOn: $rulers)
                Toggle("Grid", isOn: $grid)
                Toggle("Dynamic Guides", isOn: $dynamicGuides)
            }
            Section("Snap") {
                Toggle("Snap to Points", isOn: $snapPoints)
                Toggle("Snap to Edges", isOn: $snapEdges)
                Toggle("Snap to Grid", isOn: $snapGrid)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
