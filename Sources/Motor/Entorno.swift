import Foundation

/// Como se reconoce lo que hay adentro de cada carpeta.
enum Modo {
    case identificador      // solo por identificador (Containers, HTTPStorages...)
    case idYNombre          // identificador o nombre (Application Support, Caches...)
    case registros          // idem, pero "Warp.log.old.0" cuenta como "Warp"
    case informes           // informes de fallos: "Nombre-2026-01-01.ips", "Nombre_UUID.plist"
    case grupos             // Group Containers
    case complementos       // .plugin, .prefPane, .qlgenerator...
    case launchd            // tareas de arranque
    case ocultas            // ~/.algo
    case datosDeTerminal    // ~/.config, ~/.cache...
    case enlaces            // comandos de terminal que apuntan a la app
    case homebrew           // Caskroom
}

public struct Lugar {
    public let url: URL
    public let categoria: Categoria
    let modo: Modo
}

public enum Categoria: String, CaseIterable, Sendable {
    case app = "Aplicación"
    case datos = "Datos de la app"
    case cache = "Caché y temporales"
    case preferencias = "Preferencias"
    case registros = "Registros e informes de fallos"
    case arranque = "Arranque y procesos en segundo plano"
    case complementos = "Complementos"
    case terminal = "Terminal y Homebrew"
    case recibos = "Recibos de instalación"

    public var titulo: String { String(localized: String.LocalizationValue(rawValue)) }
}

/// Todas las rutas salen de aca, asi las pruebas corren sobre una Mac de mentira.
public struct Entorno {
    public let home: URL
    public let raiz: URL
    public let cacheUsuario: URL?
    public let temporalesUsuario: URL?
    public let carpetasDeApps: [URL]
    public let lugares: [Lugar]

    public init(home: URL, raiz: URL, cacheUsuario: URL?, temporalesUsuario: URL?) {
        self.home = home
        self.raiz = raiz
        self.cacheUsuario = cacheUsuario
        self.temporalesUsuario = temporalesUsuario
        carpetasDeApps = [raiz.appendingPathComponent("Applications"), home.appendingPathComponent("Applications")]

        var l: [Lugar] = []
        for (base, esHome) in [(home.appendingPathComponent("Library"), true), (raiz.appendingPathComponent("Library"), false)] {
            func sumar(_ ruta: String, _ c: Categoria, _ m: Modo) {
                l.append(Lugar(url: base.appendingPathComponent(ruta), categoria: c, modo: m))
            }
            sumar("Application Support", .datos, .idYNombre)
            sumar("Caches", .cache, .idYNombre)
            sumar("Preferences", .preferencias, .idYNombre)
            sumar("Logs", .registros, .registros)
            sumar("Logs/DiagnosticReports", .registros, .informes)
            sumar("LaunchAgents", .arranque, .launchd)
            for c in ["Internet Plug-Ins", "PreferencePanes", "QuickLook", "Spotlight", "Screen Savers", "Input Methods",
                      "Services", "Audio/Plug-Ins/HAL", "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3"] {
                sumar(c, .complementos, .complementos)
            }
            if esHome {
                sumar("Containers", .datos, .identificador)
                sumar("Group Containers", .datos, .grupos)
                sumar("Application Scripts", .datos, .grupos)
                sumar("WebKit", .datos, .identificador)
                sumar("HTTPStorages", .cache, .identificador)
                sumar("Cookies", .cache, .identificador)
                sumar("Saved Application State", .cache, .identificador)
                sumar("Preferences/ByHost", .preferencias, .identificador)
                sumar("Application Support/CrashReporter", .registros, .informes)
                sumar("Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments", .preferencias, .identificador)
            } else {
                sumar("LaunchDaemons", .arranque, .launchd)
                sumar("PrivilegedHelperTools", .arranque, .identificador)
            }
        }
        if let c = cacheUsuario { l.append(Lugar(url: c, categoria: .cache, modo: .identificador)) }
        if let t = temporalesUsuario {
            l.append(Lugar(url: t, categoria: .cache, modo: .identificador))
            // Al lado de T, macOS guarda en X las copias que hacen Chrome y otros para verificar su firma.
            l.append(Lugar(url: t.deletingLastPathComponent().appendingPathComponent("X"), categoria: .cache, modo: .identificador))
        }
        l.append(Lugar(url: raiz.appendingPathComponent("Users/Shared"), categoria: .datos, modo: .datosDeTerminal))
        l.append(Lugar(url: home, categoria: .terminal, modo: .ocultas))
        for r in [".config", ".cache", ".local/share", ".local/state"] {
            l.append(Lugar(url: home.appendingPathComponent(r), categoria: .terminal, modo: .datosDeTerminal))
        }
        for r in ["usr/local/bin", "opt/homebrew/bin"] {
            l.append(Lugar(url: raiz.appendingPathComponent(r), categoria: .terminal, modo: .enlaces))
        }
        for r in [".local/bin", "bin"] {
            l.append(Lugar(url: home.appendingPathComponent(r), categoria: .terminal, modo: .enlaces))
        }
        for r in ["opt/homebrew/Caskroom", "usr/local/Caskroom"] {
            l.append(Lugar(url: raiz.appendingPathComponent(r), categoria: .terminal, modo: .homebrew))
        }
        lugares = l
    }

    public static func real() -> Entorno {
        func darwin(_ n: Int32) -> URL? {
            var b = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard confstr(n, &b, b.count) > 0 else { return nil }
            return URL(fileURLWithPath: String(cString: b))
        }
        return Entorno(home: FileManager.default.homeDirectoryForCurrentUser, raiz: URL(fileURLWithPath: "/"),
                       cacheUsuario: darwin(_CS_DARWIN_USER_CACHE_DIR), temporalesUsuario: darwin(_CS_DARWIN_USER_TEMP_DIR))
    }

    /// Sin acceso total al disco macOS esconde parte de los datos. Se prueba con un archivo que solo se lee con ese permiso.
    public var tieneAccesoTotal: Bool {
        let f = open(home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path, O_RDONLY)
        guard f >= 0 else { return false }
        close(f)
        return true
    }

    /// Carpetas que macOS protege: leerlas sin permiso abre un cartel por cada app.
    public func estaProtegida(_ url: URL) -> Bool {
        ["Library/Containers/", "Library/Group Containers/"].contains { url.path.hasPrefix(home.appendingPathComponent($0).path + "/") }
    }
}
