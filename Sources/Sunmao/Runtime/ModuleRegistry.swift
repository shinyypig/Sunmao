/// Every host module a plugin can be given. Keep one entry per line, in
/// alphabetical order of the namespace.
enum ModuleRegistry {
    static let all: [HostModule.Type] = [
        AppsModule.self,
        BluetoothModule.self,
        ClipboardModule.self,
        GestureModule.self,
        HotkeyModule.self,
        HTTPModule.self,
        ImageModule.self,
        InputModule.self,
        InputSourceModule.self,
        NotifyModule.self,
        OCRModule.self,
        PowerModule.self,
        ScreenshotModule.self,
        SelectionModule.self,
        SettingsModule.self,
        StorageModule.self,
        UIModule.self,
        WindowModule.self,
    ]
}
