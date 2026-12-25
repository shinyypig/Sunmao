/// Every host module a plugin can be given. Keep one entry per line, in
/// alphabetical order of the namespace.
enum ModuleRegistry {
    static let all: [HostModule.Type] = [
        ClipboardModule.self,
        HTTPModule.self,
        ImageModule.self,
        NotifyModule.self,
        OCRModule.self,
        ScreenshotModule.self,
        StorageModule.self,
        WindowModule.self,
    ]
}
