import Foundation

enum Texto {
    /// "Grok Bot" y "grok-bot" quedan iguales: "grokbot".
    static func compacto(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// "Claude-3p" pasa a "claude 3p". Sirve para comparar por palabra entera.
    static func palabras(_ s: String) -> String {
        s.lowercased()
            .split { c in !c.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) } }
            .joined(separator: " ")
    }

    /// Tambien "group.com.apple.mail" o "systemgroup.com.apple.icloud".
    static func esDeApple(_ archivo: String) -> Bool {
        let n = archivo.lowercased()
        return n.hasPrefix("com.apple.") || n.contains(".com.apple.")
    }

    /// Nombres que no identifican a ninguna app: nunca sirven como prueba.
    static let genericos: Set<String> = [
        "app", "apps", "application", "desktop", "launcher", "helper", "electron", "script", "main", "run",
        "runsh", "update", "updater", "agent", "client", "mac", "macos", "osx", "stable", "beta", "ui", "gui",
        "google", "microsoft", "apple", "adobe", "caches", "cache", "logs", "local", "share", "config", "bin",
        "crashreporter", "diagnosticreports", "java", "python", "node", "default", "data", "temp", "tmp",
        "server", "service", "player", "browser", "shared", "common", "library", "user", "users",
    ]

    /// Carpetas del propio macOS que no llevan el prefijo com.apple.
    static let delSistema: Set<String> = [
        "addressbook", "animoji", "appstore", "byhost", "callhistorydb", "callhistorytransactions", "clouddocs",
        "cloudkit", "controlcenter", "crashreporter", "differentialprivacy", "diskimages", "dock", "facetime",
        "familycircle", "fileprovider", "gamekit", "geoservices", "homebrew", "icdd", "icloud", "ilifemediabrowser",
        "knowledge", "mobilesync", "music", "networkserviceproxy", "passkit", "photos", "safari", "mail", "messages",
        "notes", "calendar", "calendars", "reminders", "spotlight", "syncservices", "systempreferences", "finder",
        "loginwindow", "pbs", "metadata", "keychains", "colorsync", "diagnosticreports", "sync", "assistant",
    ]
}
