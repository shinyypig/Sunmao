/// Every host module a plugin can be given. Keep one entry per line, in
/// alphabetical order of the namespace.
enum ModuleRegistry {
    static let all: [HostModule.Type] = [
        StorageModule.self,
    ]
}
