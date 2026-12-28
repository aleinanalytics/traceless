import AppKit

/// Encuentra apps que ya no estan pero dejaron archivos.
///
/// Solo cuenta lo que lleva un identificador de app en una carpeta donde macOS lo pone. Una carpeta suelta con un nombre
/// cualquiera no alcanza: puede ser de un comando de terminal o de algo hecho a mano.
public struct Restos {
    let entorno: Entorno
    let instaladas: [AppInstalada]
    /// Identificadores de apps que estan fuera de Aplicaciones: otros discos, carpetas de trabajo, o abiertas ahora.
    let deAfuera: Set<String>
    /// Ultima consulta por un identificador puntual.
    let registrada: (String) -> Bool

    public init(entorno: Entorno, instaladas: [AppInstalada], deAfuera: Set<String>, registrada: @escaping (String) -> Bool) {
        self.entorno = entorno
        self.instaladas = instaladas
        self.deAfuera = Set(deAfuera.map { $0.lowercased() })
        self.registrada = registrada
    }

    /// Con lo que macOS sabe de esta Mac.
    public static func reales(_ e: Entorno, _ instaladas: [AppInstalada]) -> Restos {
        Restos(entorno: e, instaladas: instaladas, deAfuera: idsDeAfuera(e), registrada: { id in
            NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).contains { !esDescarte($0.path, e) }
        })
    }

    /// Una copia en la Papelera o una actualizacion a medio bajar no cuentan como app instalada.
    static func esDescarte(_ ruta: String, _ e: Entorno) -> Bool {
        ruta.contains("/.Trash/") || ruta.contains("/.Trashes/") || Disco.dentro(ruta, e.home.path + "/Library/Caches")
    }

    private static func idsDeAfuera(_ e: Entorno) -> Set<String> {
        var ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let apps = Proceso.correr("/usr/bin/mdfind", ["kMDItemContentType == 'com.apple.application-bundle'"]).salida.split(separator: "\n").map(String.init)
        for r in apps where !r.hasPrefix("/System/") && !esDescarte(r, e) {
            if let i = Disco.plist(URL(fileURLWithPath: r + "/Contents/Info.plist"))?["CFBundleIdentifier"] as? String { ids.insert(i) }
        }
        return ids
    }

    // MARK: Identificadores

    /// Bibliotecas que muchas apps llevan adentro y guardan con su propio nombre. No son apps.
    static let componentes = ["org.webkit.", "com.segment.", "com.launchdarkly.", "com.firebase.", "com.google.firebase.",
                              "io.sentry.", "com.breakpad.", "org.sparkle-project.", "com.github.electron", "org.chromium.", "org.cups.",
                              "org.swift.", "com.google.keystone", "com.google.googleupdater", "com.crashlytics.", "com.bugsnag.",
                              "com.mixpanel.", "com.amplitude.", "com.datadoghq.", "com.plausiblelabs.", "com.facebook.sdk",
                              "net.java.", "org.openjdk.", "com.oracle.java", "org.python.", "org.nodejs."]

    /// "com.marca.App.plist" da "com.marca.App". nil si no tiene forma de identificador.
    static func identificador(_ archivo: String) -> String? {
        var s = archivo
        for f in [".plist", ".binarycookies", ".savedState", ".ShipIt", ".sfl2", ".sfl3", ".sfl4"] where s.lowercased().hasSuffix(f.lowercased()) { s = String(s.dropLast(f.count)) }
        guard s.range(of: "^[A-Za-z]{2,12}(\\.[A-Za-z0-9_-]+){2,5}$", options: .regularExpression) != nil else { return nil }
        let m = s.lowercased()
        // Un codigo largo al final es de una sesion o de una cuenta, no de una app.
        guard !Texto.esDeApple(m), !m.hasPrefix("group."), !m.hasSuffix(".cli"), !componentes.contains(where: { m.hasPrefix($0) }), s.split(separator: ".").allSatisfy({ $0.count <= 40 && UUID(uuidString: String($0)) == nil }) else { return nil }
        return s
    }

    /// Donde macOS usa el identificador de la app como nombre. Las tareas de arranque no cuentan: suelen ser propias.
    private var evidencia: [URL] {
        ["Containers", "Preferences", "Application Support", "HTTPStorages", "WebKit", "Saved Application State"].map { entorno.home.appendingPathComponent("Library/" + $0) }
    }

    private func esPrefijo(_ a: String, _ b: String) -> Bool { a == b || b.hasPrefix(a + ".") }

    /// La app sigue en algun lado, entera o como parte de otra.
    func sigue(_ id: String) -> Bool {
        let m = id.lowercased(), conocida = Self.conocidas[m] != nil, ultimo = Texto.compacto(m.split(separator: ".").last.map(String.init) ?? "")
        for a in instaladas {
            for i in a.internos.union(a.grupos.map(Buscador.sinPrefijoDeGrupo)).union([a.idMin]) where !i.isEmpty {
                // Al reves ("com.marca.App.Ayudante" instalado) la app puede vivir dentro de otra. Si es conocida se sabe que no.
                if esPrefijo(i, m) || (!conocida && esPrefijo(m, i)) { return true }
            }
            if a.nombres.contains(ultimo) || a.nombresDebiles.contains(ultimo) { return true }
        }
        return deAfuera.contains { esPrefijo($0, m) || (!conocida && esPrefijo(m, $0)) } || registrada(id)
    }

    /// Dia lleva adentro el motor de Arc y guarda como "company.thebrowser.browser.helper": eso es de Dia, no un resto de Arc.
    private func enUso(_ h: Hallazgo) -> Bool {
        var n = h.url.lastPathComponent
        if let r = n.range(of: "^([A-Z0-9]{10}\\.)?(group\\.)?", options: .regularExpression) { n.removeSubrange(r) }
        guard let i = Self.identificador(n) else { return false }
        let m = i.lowercased()
        return deAfuera.contains { esPrefijo($0, m) } || registrada(i)
    }

    /// Queda algo del mismo fabricante: otra app, o un programa que arranca solo.
    private func fabricantesPresentes() -> Set<String> {
        var r = Set((instaladas.map(\.idMin) + deAfuera).compactMap(AppInstalada.prefijoDeFabricante))
        for l in entorno.lugares where l.modo == .launchd {
            for u in Disco.contenido(l.url) where u.pathExtension == "plist" {
                guard let d = Disco.plist(u), let p = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first,
                      p.hasPrefix("/"), !p.contains("/PrivilegedHelperTools/"), Disco.existe(URL(fileURLWithPath: p)),
                      let f = AppInstalada.prefijoDeFabricante(d["Label"] as? String ?? "") else { continue }
                r.insert(f)
            }
        }
        return r
    }

    // MARK: Busqueda

    public func buscar() -> [(app: AppInstalada, hallazgos: [Hallazgo])] {
        var ids: [String: String] = [:] // en minusculas -> como esta escrito
        for u in evidencia.flatMap(Disco.contenido) {
            if let i = Self.identificador(u.lastPathComponent), ids[i.lowercased()] == nil { ids[i.lowercased()] = i }
        }
        let presentes = fabricantesPresentes()
        // Si queda algo del fabricante no hay forma segura de saber si es de una app borrada o de un componente en uso,
        // salvo que se sepa de antemano que ese identificador es el de una app.
        let sueltos = ids.filter { k, v in
            let quedaAlgo = AppInstalada.prefijoDeFabricante(k).map(presentes.contains) ?? false
            return (!quedaAlgo || Self.conocidas.keys.contains { esPrefijo($0, k) }) && !sigue(v)
        }

        // "com.marca.App.Widget" va con "com.marca.App". Si falta esa base, se juntan por los tres primeros tramos.
        var grupos: [String: Set<String>] = [:]
        for k in sueltos.keys {
            let tres = k.split(separator: ".").prefix(3).joined(separator: ".")
            let hermanos = sueltos.keys.filter { esPrefijo(tres, $0) }
            let base = hermanos.count == 1 ? k : hermanos.first { b in hermanos.allSatisfy { esPrefijo(b, $0) } } ?? tres
            grupos[base, default: []].insert(k)
        }
        // Un ayudante suelto ("com.marca.xpcmounter") va con la app de su fabricante, si hay una sola.
        var ayudantes: [String: Set<String>] = [:]
        for k in grupos.keys where k.range(of: "(helper|xpc[a-z]*|plugin|extension|service|agent|daemon|installer|updater)$", options: .regularExpression) != nil {
            guard let f = AppInstalada.prefijoDeFabricante(k) else { continue }
            let otras = grupos.keys.filter { $0 != k && AppInstalada.prefijoDeFabricante($0) == f }
            if otras.count == 1 { ayudantes[otras[0], default: []].insert(k); grupos[k] = nil }
        }
        let apps = grupos.keys.map { k -> AppInstalada in
            // Si la base no aparece sola, se recupera como estaba escrita desde uno de sus componentes.
            let escrito = sueltos[k] ?? sueltos.first { esPrefijo(k, $0.key) }.map { String($0.value.prefix(k.count)) } ?? k
            return AppInstalada(desinstalada: escrito, nombre: Self.nombre(escrito), confiable: Self.conocidas[k] != nil, componentes: ayudantes[k] ?? [])
        }
        // Cada una se compara contra las instaladas y tambien contra las otras desinstaladas.
        let b = Buscador(entorno: entorno, instaladas: instaladas + apps, recibos: { _ in [] })
        return apps.compactMap { a in
            let r = b.buscar(a).filter { !enUso($0) }
            guard r.contains(where: { $0.nivel == .seguro }) else { return nil }
            guard let c = comando(a) else { return (a, r) }
            // El programa de terminal con ese nombre puede compartir los datos: no se marca nada solo.
            return (a, r.map { h in
                h.nivel == .posible ? h : Hallazgo(url: h.url, categoria: h.categoria, nivel: .posible,
                    motivo: String(localized: "Ojo: el comando \"\(c)\" de la terminal también puede usarla"), accion: h.accion)
            })
        }.sorted { $0.0.nombre.localizedStandardCompare($1.0.nombre) == .orderedAscending }
    }

    private func comando(_ a: AppInstalada) -> String? {
        a.nombres.union(a.nombresDebiles).sorted().first { n in
            entorno.lugares.contains { $0.modo == .enlaces && Disco.existe($0.url.appendingPathComponent(n)) }
                || Disco.existe(entorno.home.appendingPathComponent(".\(n)/bin/\(n)"))
        }
    }

    /// Apps conocidas cuyo identificador no alcanza para saber el nombre, y que guardan en una carpeta con ese nombre exacto.
    static let conocidas = [
        "company.thebrowser.browser": "Arc", "company.thebrowser.dia": "Dia", "com.todesktop.230313mzl4w4u92": "Cursor",
        "com.daisydiskapp.daisydiskstandalone": "DaisyDisk", "com.openai.chat": "ChatGPT", "com.google.antigravity": "Antigravity",
        "com.google.chrome": "Google Chrome", "com.microsoft.edgemac": "Microsoft Edge", "com.microsoft.vscode": "Visual Studio Code",
        "com.microsoft.rdc.macos": "Windows App", "com.tinyspeck.slackmacgap": "Slack", "com.hnc.discord": "Discord",
        "ru.keepcoder.telegram": "Telegram", "us.zoom.xos": "zoom.us", "org.mozilla.firefox": "Firefox", "com.brave.browser": "Brave Browser",
        "com.vivaldi.vivaldi": "Vivaldi", "com.operasoftware.opera": "Opera", "ch.protonvpn.mac": "ProtonVPN", "org.filezilla-project.filezilla": "FileZilla",
    ]

    /// "com.marca.reader" es "Marca", no "Reader".
    private static let vagos: Set<String> = ["ide", "appstore", "console", "macosx", "reader", "studio", "sync", "writer", "editor", "viewer", "profiler",
                                             "manager", "pro", "lite", "free", "standalone", "setapp", "suite", "tool", "tools", "installer", "x", "one"]

    static func nombre(_ id: String) -> String {
        if let n = conocidas[id.lowercased()] { return n }
        let t = id.split(separator: ".").map(String.init), ultimo = t.last ?? id
        // "ai.marca.desktop": el ultimo tramo no dice nada, el nombre es el del fabricante.
        let vago = ultimo.count < 3 || Texto.genericos.contains(Texto.compacto(ultimo)) || Self.vagos.contains(ultimo.lowercased())
        var n = vago && t.count > 1 ? t[1] : ultimo
        n = n.replacingOccurrences(of: "[-_](mac|macos|osx|desktop|browser)$", with: "", options: [.regularExpression, .caseInsensitive])
        n = n.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return n == n.lowercased() ? n.capitalized : n
    }
}
