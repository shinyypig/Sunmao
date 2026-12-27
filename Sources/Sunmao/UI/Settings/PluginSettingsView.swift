import AppKit
import Observation
import SwiftUI

/// What the settings page needs beyond the stored values.
@MainActor
@Observable
final class PluginSettingsModel {
    /// Counts changes to the settings store, which SwiftUI cannot observe by
    /// itself. Reading a value through `value(of:plugin:)` depends on it.
    private var revision = 0
    /// Why the keys just pressed were refused, by plugin and setting key.
    private var recorderProblems: [String: String] = [:]

    /// The open list of a setting of the type `apps`.
    private var chooser: (setting: String, model: AppChooserModel)?

    func storeChanged() {
        revision += 1
    }

    func value(of setting: SettingDefinition, plugin id: String) -> SettingValue {
        _ = revision
        return SettingsStore.shared.value(for: setting, plugin: id)
    }

    func recorderProblem(_ setting: SettingDefinition, plugin id: String) -> String? {
        recorderProblems["\(id)/\(setting.key)"]
    }

    func chooser(_ setting: SettingDefinition, plugin id: String) -> Binding<AppChooserModel?> {
        let name = "\(id)/\(setting.key)"
        return Binding(
            get: { self.chooser?.setting == name ? self.chooser?.model : nil },
            set: { model in
                if let model {
                    self.chooser = (name, model)
                } else if self.chooser?.setting == name {
                    self.chooser = nil
                }
            })
    }

    func clearRecorderProblems() {
        recorderProblems = [:]
    }

    func setRecorderProblem(_ problem: String?, _ setting: SettingDefinition, plugin id: String) {
        recorderProblems["\(id)/\(setting.key)"] = problem
    }
}

/// The settings a plugin declares in its manifest. Every change is stored,
/// and reaches the plugin, at once.
struct PluginSettingsView: View {
    let pluginID: String
    let settings: [SettingDefinition]
    let model: PluginSettingsModel

    /// Not secrets: they cannot be brought back, and have their own button.
    private var resettable: [SettingDefinition] { settings.filter { $0.kind != .secret } }

    var body: some View {
        Form {
            Section {
                ForEach(settings, id: \.key) { setting in
                    PluginSettingRow(pluginID: pluginID, setting: setting, siblings: settings, model: model)
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button(L("Restore Defaults")) {
                        endEditing()
                        for setting in resettable { SettingsStore.shared.reset(setting, plugin: pluginID) }
                    }
                    .disabled(resettable.allSatisfy { model.value(of: $0, plugin: pluginID) == $0.defaultValue })
                }
            }
        }
        .formStyle(.grouped)
        // The plugin can change its settings too. Posted on the main queue.
        .onReceive(NotificationCenter.default.publisher(for: SettingsStore.didChange)) { _ in
            model.storeChanged()
        }
        .onDisappear { model.clearRecorderProblems() }
        // No field or recorder may carry over to another plugin.
        .id(pluginID)
    }
}

/// Buttons do not take the focus from a text field, so an unfinished entry
/// has to be handed over before they change its value.
@MainActor
private func endEditing() {
    NSApp.keyWindow?.makeFirstResponder(nil)
}

private struct PluginSettingRow: View {
    let pluginID: String
    let setting: SettingDefinition
    let siblings: [SettingDefinition]
    let model: PluginSettingsModel

    private var value: SettingValue { model.value(of: setting, plugin: pluginID) }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                resetButton
                control
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(setting.title)
                if let description = setting.description, !description.isEmpty {
                    note(description)
                }
                if setting.kind == .number, let range = NumberSetting.range(min: setting.min, max: setting.max) {
                    note(range)
                }
                if setting.kind == .hotkey, let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var resetButton: some View {
        if value != setting.defaultValue {
            Button(L("Reset %@ to Default", setting.title), systemImage: "arrow.uturn.backward") {
                endEditing()
                SettingsStore.shared.reset(setting, plugin: pluginID)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(setting.kind == .secret ? L("Remove from the keychain") : L("Reset to default"))
        }
    }

    @ViewBuilder
    private var control: some View {
        switch setting.kind {
        case .toggle:
            Toggle(setting.title, isOn: Binding(
                get: { value == .bool(true) },
                set: { store(.bool($0)) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
        case .text:
            CommitTextField(title: setting.title, text: string, placeholder: setting.placeholder) { text in
                store(.string(text))
                return text
            }
            .frame(width: 200)
        case .number:
            numberField
        case .select:
            // By position: option values can be of any type.
            Picker(setting.title, selection: Binding(
                get: { setting.options.firstIndex { $0.value == value } ?? 0 },
                set: { store(setting.options[$0].value) }
            )) {
                ForEach(setting.options.indices, id: \.self) { index in
                    Text(setting.options[index].title).tag(index)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        case .hotkey:
            hotkeyField
        case .apps:
            AppsSetting(
                title: setting.title, ids: apps(in: value), chooser: model.chooser(setting, plugin: pluginID)
            ) { id in
                // As it is now: the plugin may just have changed it.
                var ids = Set(apps(in: SettingsStore.shared.value(for: setting, plugin: pluginID)))
                if ids.remove(id) == nil { ids.insert(id) }
                store(.list(ids.sorted()))
            }
        case .secret:
            SecretField(title: setting.title, isSet: !string.isEmpty, placeholder: setting.placeholder) {
                store(.string($0))
            }
            .frame(width: 200)
        }
    }

    // MARK: Number

    private var numberField: some View {
        HStack(spacing: 4) {
            CommitTextField(title: setting.title, text: NumberSetting.text(number), alignment: .right) { text in
                if let number = NumberSetting.parse(text) { store(.number(number)) }
                // Back to the old value if that was no number, and to the
                // nearest allowed one if it was out of range.
                return NumberSetting.text(storedNumber)
            }
            .frame(width: 80)
            Stepper(
                setting.title,
                onIncrement: number < setting.max ?? .infinity ? { step(up: true) } : nil,
                onDecrement: number > setting.min ?? -.infinity ? { step(up: false) } : nil
            )
            .labelsHidden()
        }
    }

    private var number: Double {
        if case .number(let number) = value { number } else { 0 }
    }

    /// The value as it is now, not as of the last time the row was drawn.
    private var storedNumber: Double {
        if case .number(let number) = SettingsStore.shared.value(for: setting, plugin: pluginID) { number } else { 0 }
    }

    private func step(up: Bool) {
        endEditing()
        store(.number(NumberSetting.stepped(
            storedNumber, up: up, step: setting.step, min: setting.min, max: setting.max)))
    }

    // MARK: Hot key

    private var hotkeyField: some View {
        HStack(spacing: 4) {
            HotkeyRecorder(title: setting.title, combo: string) { combo in
                // The default may be spelled differently; storing it as is
                // keeps the setting recognizable as unchanged.
                if case .string(let standard) = setting.defaultValue, HotkeyText.areSame(combo, standard) {
                    store(setting.defaultValue)
                } else {
                    store(.string(combo))
                }
            } report: { problem in
                model.setRecorderProblem(problem, setting, plugin: pluginID)
            }
            .frame(width: 140)
            if !string.isEmpty {
                Button(L("Remove Shortcut"), systemImage: "xmark.circle.fill") { store(.string("")) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L("Remove the shortcut"))
            }
        }
    }

    private var warning: String? {
        if let problem = model.recorderProblem(setting, plugin: pluginID) { return problem }
        guard !string.isEmpty else { return nil }
        if HotkeyText.symbols(for: string) == nil { return L("This is not a valid shortcut. Record a new one.") }
        let other = siblings.first { other in
            guard other.kind == .hotkey, other.key != setting.key,
                  case .string(let combo) = model.value(of: other, plugin: pluginID)
            else { return false }
            return HotkeyText.areSame(combo, string)
        }
        return other.map { L("Also used by “%@”.", $0.title) }
    }

    // MARK: Values

    private var string: String {
        if case .string(let string) = value { string } else { "" }
    }

    private func apps(in value: SettingValue) -> [String] {
        if case .list(let ids) = value { ids } else { [] }
    }

    private func store(_ value: SettingValue) {
        do {
            try SettingsStore.shared.set(value, for: setting, plugin: pluginID)
        } catch {
            // Most likely the keychain. Saying nothing would look like success.
            NSAlert(error: error).runModal()
        }
    }
}
