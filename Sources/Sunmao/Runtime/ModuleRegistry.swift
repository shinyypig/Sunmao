/// Every host module a plugin can be given. Keep one entry per line, in
/// alphabetical order of the namespace.
enum ModuleRegistry {
    static let all: [HostModule.Type] = [
        ClipboardModule.self,
        ImageModule.self,
        OCRModule.self,
        ScreenshotModule.self,
        StorageModule.self,
    ]
}
