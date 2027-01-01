import Foundation

/// Small JSON files next to the ring database. Nothing here leaves the phone.
enum LocalStore {
    static func url(_ name: String) -> URL { DB.url.deletingLastPathComponent().appendingPathComponent(name + ".json") }
    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func save<T: Encodable>(_ value: T, _ name: String) {
        // Readable while locked after the first unlock, so a workout can keep saving.
        do {
            try JSONEncoder().encode(value).write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { dlog("store", "could not save \(name): \(error)") }
    }
    static func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}
