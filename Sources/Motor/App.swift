import Foundation
import Security

public struct AppInstalada: Identifiable, Hashable, Sendable {
    public let url: URL
    public let nombre: String
    public let identificador: String
    public let version: String
    /// Nombres con los que la app se presenta, ya compactados.
    let nombres: Set<String>
    /// Pistas flojas: ejecutable y ultimo tramo del identificador.
    let nombresDebiles: Set<String>
    let frases: Set<String>
    /// Identificadores de extensiones, ayudantes y widgets que vienen adentro.
    let internos: Set<String>
    /// Contenedores compartidos declarados en la firma.
    let grupos: Set<String>
    let actualizador: String?
    /// "com.openai" o "io.github.alguien". nil si no se puede deducir.
    let prefijoFabricante: String?
    let fabricante: String?

    public var id: String { url.path }
    public static func == (a: Self, b: Self) -> Bool { a.url == b.url }
    public func hash(into h: inout Hasher) { h.combine(url) }

    var idMin: String { identificador.lowercased() }

    public var esDeApple: Bool { idMin.hasPrefix("com.apple.") }

    public init?(url: URL) {
        let url = url.standardizedFileURL
        guard url.pathExtension.lowercased() == "app" else { return nil }
        var base = url.appendingPathComponent("Contents")
        if !Disco.existe(base.appendingPathComponent("Info.plist")) {
            // Apps de iPhone/iPad instaladas en la Mac.
            guard let w = Disco.contenido(url.appendingPathComponent("Wrapper")).first(where: { $0.pathExtension == "app" }) else { return nil }
            base = w
        }
        guard let info = Disco.plist(base.appendingPathComponent("Info.plist")) else { return nil }
        func texto(_ k: String) -> String { ((info[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        self.url = url
        let archivo = url.deletingPathExtension().lastPathComponent
        nombre = archivo
        let ident = texto("CFBundleIdentifier")
        // Un identificador vacio o de un solo tramo coincidiria con cualquier cosa.
        identificador = ident.split(separator: ".").count >= 2 && ident.count >= 5 ? ident : ""
        version = texto("CFBundleShortVersionString").isEmpty ? texto("CFBundleVersion") : texto("CFBundleShortVersionString")

        func util(_ s: String) -> Bool { s.count >= 3 && !Texto.genericos.contains(s) && !Texto.delSistema.contains(s) }
        let propios = [archivo, texto("CFBundleName"), texto("CFBundleDisplayName")]
        nombres = Set(propios.map(Texto.compacto).filter(util))
        frases = Set(propios.map(Texto.palabras).filter { $0.count >= 5 && util(Texto.compacto($0)) })

        let tramos = identificador.lowercased().split(separator: ".").map(String.init)
        nombresDebiles = Set([texto("CFBundleExecutable"), tramos.last ?? ""].map(Texto.compacto).filter(util)).subtracting(nombres)

        let alojados: Set<String> = ["com.github", "io.github", "com.gitlab", "io.gitlab", "com.electron", "com.todesktop", "com.electronjs", "org.electron"]
        if tramos.count >= 3 {
            let dos = tramos[0] + "." + tramos[1]
            if !alojados.contains(dos) {
                prefijoFabricante = dos; fabricante = Texto.compacto(tramos[1])
            } else if dos.hasSuffix("github") || dos.hasSuffix("gitlab") {
                prefijoFabricante = dos + "." + tramos[2]; fabricante = Texto.compacto(tramos[2])
            } else { prefijoFabricante = nil; fabricante = nil }
        } else { prefijoFabricante = nil; fabricante = nil }

        var ids = Set<String>(), paquetes = [url]
        for carpeta in ["PlugIns", "Extensions", "XPCServices", "Helpers", "Frameworks", "MacOS", "Library/LoginItems",
                        "Library/LaunchServices", "Library/LaunchAgents", "Library/LaunchDaemons", "Library/SystemExtensions",
                        "Library/QuickLook", "Library/Spotlight"] {
            for u in Disco.contenido(base.appendingPathComponent(carpeta)) where ["app", "appex", "xpc", "systemextension", "qlgenerator", "mdimporter"].contains(u.pathExtension) {
                paquetes.append(u)
                if let i = Disco.plist(u.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String { ids.insert(i.lowercased()) }
            }
        }
        if let k = info["SMPrivilegedExecutables"] as? [String: Any] { ids.formUnion(k.keys.map { $0.lowercased() }) }
        internos = ids.filter { i in
            i.split(separator: ".").count >= 3 && !["com.apple.", "org.sparkle-project.", "com.github.electron"].contains { i.hasPrefix($0) }
        }
        grupos = Set(paquetes.flatMap(Self.gruposDeLaFirma).map { $0.lowercased() })

        let yml = try? String(contentsOf: base.appendingPathComponent("Resources/app-update.yml"), encoding: .utf8)
        actualizador = yml?.split(separator: "\n").first { $0.hasPrefix("updaterCacheDirName:") }
            .map { $0.dropFirst("updaterCacheDirName:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'\r")).lowercased() }
            .flatMap { $0.count >= 4 ? $0 : nil }
    }

    private static func gruposDeLaFirma(_ u: URL) -> [String] {
        var c: SecStaticCode?
        guard SecStaticCodeCreateWithPath(u as CFURL, [], &c) == errSecSuccess, let c else { return [] }
        var d: CFDictionary?
        guard SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &d) == errSecSuccess,
              let ent = (d as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return (ent["com.apple.security.application-groups"] as? [String] ?? []).filter { !$0.isEmpty && !$0.contains("/") }
    }

    /// Todas las apps instaladas, tambien las que estan en subcarpetas como "SketchUp 2026".
    public static func instaladas(_ e: Entorno) -> [AppInstalada] {
        var r: [AppInstalada] = []
        func recorrer(_ c: URL, _ nivel: Int) {
            for u in Disco.contenido(c) {
                if u.pathExtension.lowercased() == "app" {
                    if let a = AppInstalada(url: u) { r.append(a) }
                } else if nivel < 3, !u.lastPathComponent.hasPrefix("."), Disco.esCarpeta(u) { recorrer(u, nivel + 1) }
            }
        }
        e.carpetasDeApps.forEach { recorrer($0, 0) }
        return r.sorted { $0.nombre.localizedStandardCompare($1.nombre) == .orderedAscending }
    }
}
