import Foundation

public struct ErrorDeGuardia: Error, CustomStringConvertible {
    public let description: String
}

/// Ultimo control antes de mover algo. No confia en el buscador: vuelve a verificar la ruta desde cero.
public struct Guardia {
    let entorno: Entorno
    let app: AppInstalada
    private let raices: [String]
    private let raizHome: String
    private let carpetasDeApps: [String]

    /// Carpetas ocultas de uso general. No son de ninguna app en particular.
    static let ocultasIntocables: Set<String> = [
        ".ssh", ".gnupg", ".config", ".cache", ".local", ".trash", ".git", ".zsh_history", ".zshrc", ".zprofile", ".zshenv",
        ".profile", ".bashrc", ".bash_profile", ".bash_history", ".gitconfig", ".netrc", ".aws", ".kube", ".npm", ".cargo", ".rustup",
    ]

    public init(entorno: Entorno, app: AppInstalada) {
        self.entorno = entorno
        self.app = app
        raizHome = Disco.real(entorno.home) ?? entorno.home.path
        raices = entorno.lugares.compactMap { Disco.real($0.url) }
        carpetasDeApps = entorno.carpetasDeApps.compactMap(Disco.real)
    }

    static func soloContiene(_ carpeta: URL, _ app: URL) -> Bool {
        guard let e = FileManager.default.enumerator(at: carpeta, includingPropertiesForKeys: nil) else { return false }
        for case let u as URL in e where u.pathExtension.lowercased() == "app" {
            if u.lastPathComponent != app.lastPathComponent || u.deletingLastPathComponent().lastPathComponent != carpeta.lastPathComponent { return false }
            e.skipDescendants()
        }
        return carpeta.lastPathComponent != "Utilities"
    }

    /// Devuelve la ruta real y verificada, o tira un error si no se puede tocar.
    @discardableResult
    public func validar(_ url: URL) throws -> URL {
        func no(_ m: String) -> ErrorDeGuardia { ErrorDeGuardia(description: m) }
        let nombre = url.lastPathComponent
        guard url.path.hasPrefix("/"), !nombre.isEmpty, ![".", "..", "/"].contains(nombre), !url.pathComponents.contains("..") else { throw no(String(localized: "Ruta inválida")) }
        guard !app.esDeApple, !nombre.lowercased().hasPrefix("com.apple.") else { throw no(String(localized: "Es parte de macOS")) }
        // Se resuelve la carpeta que lo contiene, pero no el ultimo tramo: si es un enlace, se mueve el enlace y no su destino.
        guard let padre = Disco.real(url.deletingLastPathComponent()) else { throw no(String(localized: "Ya no existe")) }
        let real = padre == "/" ? "/" + nombre : padre + "/" + nombre
        let u = URL(fileURLWithPath: real)
        guard Disco.existe(u) else { throw no(String(localized: "Ya no existe")) }

        let intocables = raices + carpetasDeApps + [raizHome, raizHome + "/Library"]
        guard !intocables.contains(where: { $0 == real || Disco.dentro($0, real) }) else { throw no(String(localized: "Es una carpeta general del sistema")) }
        guard !Disco.dentro(real, "/System") else { throw no(String(localized: "Es parte de macOS")) }

        if url.standardizedFileURL.path == app.url.path {
            guard u.pathExtension.lowercased() == "app", !(Disco.destinoDeEnlace(u) != nil) else { throw no(String(localized: "No es una aplicación")) }
            return u
        }
        if carpetasDeApps.contains(padre) {
            guard app.url.deletingLastPathComponent().lastPathComponent == nombre, Self.soloContiene(u, app.url) else { throw no(String(localized: "Contiene otras aplicaciones")) }
            return u
        }
        if padre == raizHome {
            guard nombre.hasPrefix("."), !Self.ocultasIntocables.contains(nombre.lowercased()) else { throw no(String(localized: "Es una carpeta personal")) }
            return u
        }
        // Directamente en una carpeta conocida, o un nivel mas abajo (carpeta del fabricante).
        let abuelo = (padre as NSString).deletingLastPathComponent
        guard raices.contains(where: { $0 != raizHome && ($0 == padre || $0 == abuelo) }) else { throw no(String(localized: "Está fuera de las carpetas permitidas")) }
        return u
    }
}
