/// Every host module a plugin can be given. Keep one entry per line, in
/// alphabetical order of the namespace.
enum ModuleRegistry {
    static let all: [HostModule.Type] = [
        ClipboardModule.self,
        GestureModule.self,
        HotkeyModule.self,
        HTTPModule.self,
        ImageModule.self,
        InputModule.self,
        NotifyModule.self,
        OCRModule.self,
        ScreenshotModule.self,
        SettingsModule.self,
        StorageModule.self,
        UIModule.self,
        WindowModule.self,
    ]
}
