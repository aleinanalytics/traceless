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

    /// Ya no esta en la Mac: solo quedan sus archivos. "url" es inventada y no existe en el disco.
    public let desinstalada: Bool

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
        desinstalada = false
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

        prefijoFabricante = Self.prefijoDeFabricante(identificador)
        fabricante = Self.nombreDeFabricante(identificador)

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

    /// Una app que ya no esta. Sin la app a la vista los nombres son una pista floja: nunca alcanzan para marcar algo solo.
    /// Salvo "confiable": un nombre que se sabe de antemano que es el de esa app.
    init(desinstalada identificador: String, nombre: String, confiable: Bool, componentes: Set<String>) {
        url = URL(fileURLWithPath: "/desinstalada/" + identificador)
        self.nombre = nombre
        self.identificador = identificador
        version = ""
        desinstalada = true
        nombres = confiable ? [Texto.compacto(nombre)] : []
        let f = Self.nombreDeFabricante(identificador)
        var debiles = [nombre, identificador.split(separator: ".").last.map(String.init) ?? ""].map(Texto.compacto)
        if let f, f.hasSuffix("app") { debiles.append(String(f.dropLast(3))) } // com.daisydiskapp.X guarda en "DaisyDisk"
        nombresDebiles = Set(debiles.filter { $0.count >= 3 && !Texto.genericos.contains($0) && !Texto.delSistema.contains($0) }).subtracting(nombres)
        frases = []
        internos = componentes
        grupos = []
        actualizador = nil
        prefijoFabricante = Self.prefijoDeFabricante(identificador)
        fabricante = f
    }

    static func prefijoDeFabricante(_ id: String) -> String? {
        let t = id.lowercased().split(separator: ".").map(String.init)
        guard t.count >= 3 else { return nil }
        let dos = t[0] + "." + t[1]
        // Estos dominios los comparten autores que no tienen nada que ver entre si.
        if ["com.github", "io.github", "com.gitlab", "io.gitlab"].contains(dos) { return dos + "." + t[2] }
        return ["com.electron", "com.todesktop", "com.electronjs", "org.electron"].contains(dos) ? nil : dos
    }

    private static func nombreDeFabricante(_ id: String) -> String? {
        prefijoDeFabricante(id)?.split(separator: ".").last.map { Texto.compacto(String($0)) }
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
