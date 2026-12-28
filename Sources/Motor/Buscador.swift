import Foundation

public enum Nivel: Int, Comparable, Sendable {
    case posible, seguro
    public static func < (a: Nivel, b: Nivel) -> Bool { a.rawValue < b.rawValue }
}

public struct Hallazgo: Identifiable, Hashable, Sendable {
    public enum Accion: Hashable, Sendable { case mover, olvidarRecibo(String) }
    public let url: URL
    public let categoria: Categoria
    public let nivel: Nivel
    public let motivo: String
    public let accion: Accion
    public var id: String { url.path }
}

/// Listar un paquete grande tarda, asi que se hace una sola vez mientras el recibo no cambie.
private enum Recibos {
    private static let llave = NSLock()
    private static var guardado: [String: (Date, Set<String>)] = [:]

    static func appsDe(_ id: String, _ recibo: URL) -> Set<String> {
        let fecha = (try? FileManager.default.attributesOfItem(atPath: recibo.path)[.modificationDate] as? Date) ?? .distantPast
        llave.lock(); defer { llave.unlock() }
        if let (f, s) = guardado[id], f == fecha { return s }
        let s = Set(Proceso.correr("/usr/sbin/pkgutil", ["--files", id]).salida.split(separator: "\n")
            .filter { $0.hasSuffix(".app/Contents/Info.plist") }.map(String.init))
        guardado[id] = (fecha, s)
        return s
    }
}

/// Encuentra lo que pertenece a una app. Regla general: ante la duda, va a "posible" y no se marca solo.
public struct Buscador {
    struct Prueba {
        let puntos: Int
        let nivel: Nivel
        let motivo: String
        var porNombre = false
    }

    let entorno: Entorno
    let instaladas: [AppInstalada]
    let recibos: (AppInstalada) -> [String]

    public init(entorno: Entorno, instaladas: [AppInstalada], recibos: @escaping (AppInstalada) -> [String] = Buscador.recibosDelSistema) {
        self.entorno = entorno
        self.instaladas = instaladas
        self.recibos = recibos
    }

    /// Paquetes de instalacion que pusieron esta app.
    public static func recibosDelSistema(_ a: AppInstalada) -> [String] {
        // "pkgutil --file-info" ya no dice el paquete, asi que se mira que archivos declara cada recibo.
        let buscado = a.url.path + "/Contents/Info.plist"
        return Disco.contenido(URL(fileURLWithPath: "/private/var/db/receipts")).compactMap { u in
            guard u.pathExtension == "plist", let d = Disco.plist(u), let id = d["PackageIdentifier"] as? String, !id.hasPrefix("com.apple.") else { return nil }
            var prefijo = (d["InstallPrefixPath"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/."))
            prefijo = prefijo.isEmpty ? "/" : "/" + prefijo + "/"
            guard buscado.hasPrefix(prefijo) else { return nil }
            let relativo = Substring(buscado.dropFirst(prefijo.count))
            return Recibos.appsDe(id, u).contains(String(relativo)) ? id : nil
        }
    }

    // MARK: Comparaciones

    /// Hermanas de la misma marca que se instalan aparte: Chrome Beta no es Chrome.
    static let variantes: Set<String> = ["beta", "canary", "nightly", "preview", "insiders", "dev", "alpha", "for", "debug"]

    /// Igual al identificador, o el identificador seguido de un punto. Nunca "empieza parecido".
    static func coincideId(_ entrada: String, _ id: String) -> (si: Bool, variante: Bool) {
        guard !id.isEmpty else { return (false, false) }
        if entrada == id { return (true, false) }
        guard entrada.hasPrefix(id + ".") else { return (false, false) }
        let sigue = entrada.dropFirst(id.count + 1).split(separator: ".").first.map(String.init) ?? ""
        return (true, variantes.contains(sigue))
    }

    static func sinPrefijoDeGrupo(_ s: String) -> String {
        var s = s
        if let r = s.range(of: "^[a-z0-9]{10}\\.", options: .regularExpression) { s.removeSubrange(r) }
        if s.hasPrefix("group.") { s.removeFirst(6) }
        return s
    }

    func porIdentificador(_ entrada: String, _ a: AppInstalada) -> Prueba? {
        let (si, variante) = Self.coincideId(entrada, a.idMin)
        if si {
            return variante
                ? Prueba(puntos: 200, nivel: .posible, motivo: String(localized: "Parece de otra versión de la misma app"))
                : Prueba(puntos: 1000 + a.idMin.count, nivel: .seguro, motivo: String(localized: "Lleva el identificador de la app"))
        }
        for i in a.internos where Self.coincideId(entrada, i).si {
            if i.hasPrefix(a.idMin + ".") { return Prueba(puntos: 1000 + i.count, nivel: .seguro, motivo: String(localized: "Es de un componente de la app")) }
            let mismoFabricante = a.prefijoFabricante.map { i.hasPrefix($0 + ".") } ?? false
            return mismoFabricante && !hayOtraDelFabricante(a)
                ? Prueba(puntos: 1000 + i.count, nivel: .seguro, motivo: String(localized: "Es de un componente que viene dentro de la app"))
                : Prueba(puntos: 300, nivel: .posible, motivo: String(localized: "Es de un componente que otras apps también pueden usar"))
        }
        if let f = a.prefijoFabricante, entrada.hasPrefix(f + ".") {
            let ultimo = Texto.compacto(entrada.split(separator: ".").last.map(String.init) ?? "")
            if a.nombres.contains(ultimo) { return Prueba(puntos: 600, nivel: .seguro, motivo: String(localized: "Mismo fabricante y mismo nombre")) }
            if entrada.hasPrefix(a.idMin) { return Prueba(puntos: 120, nivel: .posible, motivo: String(localized: "El identificador empieza igual que el de la app")) }
            if !hayOtraDelFabricante(a) { return Prueba(puntos: 100, nivel: .posible, motivo: String(localized: "Es del mismo fabricante, puede ser de otra app suya")) }
        }
        return nil
    }

    private func hayOtraDelFabricante(_ a: AppInstalada) -> Bool {
        guard let f = a.prefijoFabricante else { return true }
        return instaladas.contains { $0.idMin != a.idMin && $0.idMin.hasPrefix(f + ".") }
    }

    func porNombre(_ entrada: String, _ a: AppInstalada) -> Prueba? {
        let c = Texto.compacto(entrada)
        guard c.count >= 3, !Texto.delSistema.contains(c), !Texto.genericos.contains(c) else { return nil }
        if entrada == a.actualizador { return Prueba(puntos: 900, nivel: .seguro, motivo: String(localized: "Descargas de actualizaciones de la app")) }
        if a.nombres.contains(c) { return Prueba(puntos: 500, nivel: .seguro, motivo: String(localized: "Se llama igual que la app"), porNombre: true) }
        if a.nombresDebiles.contains(c) { return Prueba(puntos: 150, nivel: .posible, motivo: String(localized: "Coincide con un nombre interno de la app"), porNombre: true) }
        let p = Texto.palabras(entrada)
        if a.frases.contains(where: { p.hasPrefix($0 + " ") }) || a.nombresDebiles.contains(where: { $0.count >= 5 && p.hasPrefix($0 + " ") }) {
            return Prueba(puntos: 90, nivel: .posible, motivo: String(localized: "El nombre empieza igual que el de la app"), porNombre: true)
        }
        // "ZoomUpdater" para us.zoom.xos
        if let f = a.fabricante, f.count >= 4, c.hasPrefix(f), !Texto.genericos.contains(f), !hayOtraDelFabricante(a) {
            return Prueba(puntos: 80, nivel: .posible, motivo: String(localized: "Lleva el nombre del fabricante"), porNombre: true)
        }
        return nil
    }

    func prueba(_ url: URL, _ modo: Modo, _ a: AppInstalada) -> Prueba? {
        var n = url.lastPathComponent.lowercased()
        switch modo {
        case .identificador:
            // Los contenedores de apps de iPhone tienen un codigo por nombre; el identificador esta adentro.
            if UUID(uuidString: n) != nil, entorno.estaProtegida(url),
               let i = Disco.plist(url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist"))?["MCMMetadataIdentifier"] as? String {
                n = i.lowercased()
            }
            return porIdentificador(n, a)
        case .grupos:
            if a.grupos.contains(n) { return Prueba(puntos: 900, nivel: .seguro, motivo: String(localized: "La app lo declara en su firma")) }
            return porIdentificador(Self.sinPrefijoDeGrupo(n), a)
        case .idYNombre:
            if let p = porIdentificador(n, a) { return p }
            return porNombre(n.hasSuffix(".plist") ? String(n.dropLast(6)) : n, a)
        case .registros:
            if let p = porIdentificador(n, a) { return p }
            return porNombre(n.range(of: ".log").map { String(n[..<$0.lowerBound]) } ?? n, a)
        case .informes:
            guard let r = n.range(of: "[-_]([0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9a-f]{8}-)", options: .regularExpression) else { return nil }
            let base = Texto.compacto(String(n[..<r.lowerBound]))
            if a.nombres.contains(base) { return Prueba(puntos: 500, nivel: .seguro, motivo: String(localized: "Informe de fallos de la app")) }
            return a.nombresDebiles.contains(base) ? Prueba(puntos: 150, nivel: .posible, motivo: String(localized: "Informe de fallos con un nombre interno de la app")) : nil
        case .complementos:
            if let i = Disco.plist(url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String,
               let p = porIdentificador(i.lowercased(), a) { return p }
            return porNombre(url.deletingPathExtension().lastPathComponent.lowercased(), a)
        case .ocultas, .datosDeTerminal:
            if modo == .ocultas && !n.hasPrefix(".") { return nil }
            let limpio = modo == .ocultas ? String(n.dropFirst()) : n
            if modo == .datosDeTerminal, let p = porIdentificador(limpio, a) { return p }
            guard let p = porNombre(limpio, a), p.puntos >= 150 else { return nil }
            let ojo = comandoAjeno(limpio, a) ? String(localized: "Ojo: el comando \"\(limpio)\" de la terminal también puede usarla") : String(localized: "Carpeta de usuario con el nombre de la app")
            return Prueba(puntos: p.puntos, nivel: .posible, motivo: ojo, porNombre: true)
        case .launchd, .enlaces, .homebrew:
            return nil
        }
    }

    /// Hay un comando con ese nombre que no viene de la app (por ejemplo claude o codex).
    private func comandoAjeno(_ nombre: String, _ a: AppInstalada) -> Bool {
        entorno.lugares.filter { $0.modo == .enlaces }.contains { l in
            let u = l.url.appendingPathComponent(nombre)
            guard Disco.existe(u) else { return false }
            return !Disco.dentro(Disco.real(u) ?? u.path, a.url.path)
        }
    }

    // MARK: Busqueda

    /// Decide si algo es de esta app, mirando tambien si otra instalada lo reclama con mas derecho.
    private func adjudicar(_ url: URL, _ cat: Categoria, _ modo: Modo, _ a: AppInstalada) -> Hallazgo? {
        guard !Texto.esDeApple(url.lastPathComponent), let p = prueba(url, modo, a) else { return nil }
        var nivel = p.nivel, motivo = p.motivo
        for b in instaladas where b != a {
            if let q = prueba(url, modo, b), q.puntos >= 300 {
                if q.puntos > p.puntos { return nil }
                if q.puntos == p.puntos { nivel = .posible; motivo = String(localized: "También la usa \(b.nombre)") }
            }
            if p.porNombre, nivel == .seguro, b.idMin != a.idMin, let f = b.fabricante, f == Texto.compacto(url.lastPathComponent) {
                nivel = .posible; motivo = String(localized: "También puede tener datos de \(b.nombre)")
            }
        }
        return Hallazgo(url: url, categoria: cat, nivel: nivel, motivo: motivo, accion: .mover)
    }

    public func buscar(_ a: AppInstalada) -> [Hallazgo] {
        guard !a.esDeApple else { return [] }
        var r: [Hallazgo] = a.desinstalada ? [] : [Hallazgo(url: a.url, categoria: .app, nivel: .seguro, motivo: String(localized: "La aplicación"), accion: .mover)]

        for l in entorno.lugares where ![.launchd, .enlaces, .homebrew].contains(l.modo) {
            for u in Disco.contenido(l.url) {
                if let h = adjudicar(u, l.categoria, l.modo, a) { r.append(h); continue }
                // Carpeta del fabricante ("Google"): se mira adentro, nunca se ofrece entera.
                guard l.modo == .idYNombre || l.modo == .registros, let f = a.fabricante,
                      Texto.compacto(u.lastPathComponent) == f, Disco.esCarpeta(u) else { continue }
                r += Disco.contenido(u).compactMap { adjudicar($0, l.categoria, l.modo, a) }
            }
        }

        r += launchd(a, seguros: r.filter { $0.nivel == .seguro }.map(\.url.path))
        if !a.desinstalada { r += homebrew(a) }
        let seguros = r.filter { $0.nivel == .seguro }.map(\.url.path)
        for l in entorno.lugares where l.modo == .enlaces {
            for u in Disco.contenido(l.url) {
                guard let d = Disco.destinoDeEnlace(u)?.path, seguros.contains(where: { Disco.dentro(d, $0) || d == $0 }) else { continue }
                r.append(Hallazgo(url: u, categoria: l.categoria, nivel: .seguro, motivo: String(localized: "Comando de terminal que apunta a la app"), accion: .mover))
            }
        }
        if let c = carpetaPropia(a) {
            r.append(Hallazgo(url: c, categoria: .app, nivel: .seguro, motivo: String(localized: "Carpeta que solo contiene esta app"), accion: .mover))
        }
        for p in a.desinstalada ? [] : recibos(a) {
            let u = entorno.raiz.appendingPathComponent("private/var/db/receipts/\(p).plist")
            if Disco.existe(u) {
                r.append(Hallazgo(url: u, categoria: .recibos, nivel: .seguro, motivo: String(localized: "Registro del instalador"), accion: .olvidarRecibo(p)))
            }
        }
        // Lo que no pasaria el control del borrado, ni se muestra.
        let g = Guardia(entorno: entorno, app: a)
        var vistos = Set<String>()
        return r.filter { h in
            vistos.insert(h.url.path).inserted && (h.accion != .mover || (try? g.validar(h.url)) != nil)
        }
    }

    private func launchd(_ a: AppInstalada, seguros: [String]) -> [Hallazgo] {
        entorno.lugares.filter { $0.modo == .launchd }.flatMap { l in
            Disco.contenido(l.url).compactMap { u -> Hallazgo? in
                guard u.pathExtension == "plist", !Texto.esDeApple(u.lastPathComponent) else { return nil }
                let d = Disco.plist(u) ?? [:]
                let programas = [d["Program"] as? String, (d["ProgramArguments"] as? [String])?.first].compactMap { $0 }
                if programas.contains(where: { p in seguros.contains { Disco.dentro(p, $0) || p == $0 } }) {
                    return Hallazgo(url: u, categoria: .arranque, nivel: .seguro, motivo: String(localized: "Arranca un programa de la app"), accion: .mover)
                }
                return adjudicar(u, l.categoria, .identificador, a)
            }
        }
    }

    private func homebrew(_ a: AppInstalada) -> [Hallazgo] {
        entorno.lugares.filter { $0.modo == .homebrew }.flatMap { l in
            Disco.contenido(l.url).filter { cask in
                Disco.contenido(cask).contains { version in
                    Disco.contenido(version).contains { $0.pathExtension == "app" && Disco.destinoDeEnlace($0)?.path == a.url.path }
                }
            }.map { Hallazgo(url: $0, categoria: .terminal, nivel: .seguro, motivo: String(localized: "Registro de Homebrew"), accion: .mover) }
        }
    }

    /// Para casos como "/Applications/Marca 2026/Marca.app". Si hay otra app adentro, no se toca.
    private func carpetaPropia(_ a: AppInstalada) -> URL? {
        let padre = a.url.deletingLastPathComponent()
        guard entorno.carpetasDeApps.contains(padre.deletingLastPathComponent()), Guardia.soloContiene(padre, a.url) else { return nil }
        return padre
    }
}
