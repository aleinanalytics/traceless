import Foundation
@testable import Motor

// Uso:
//   Pruebas          corre las pruebas sobre una Mac de mentira
//   Pruebas --punta  borrado real en esta Mac, solo de una app falsa que crea en el momento
//   Pruebas --restos lista lo que dejaron las apps ya desinstaladas, SOLO LECTURA
//   Pruebas --real   busca en las apps instaladas, SOLO LECTURA, y controla que no haya cruces

var fallas = 0, controles = 0
func verificar(_ ok: Bool, _ que: String) {
    controles += 1
    if !ok { fallas += 1; print("FALLA  \(que)") }
}

if let i = CommandLine.arguments.firstIndex(of: "--medir") {
    let m = Disco.Medidor()
    for p in CommandLine.arguments[(i + 1)...] { print(ByteCountFormatter.string(fromByteCount: m.medir(URL(fileURLWithPath: p)), countStyle: .file), p) }
    exit(0)
}
if CommandLine.arguments.contains("--restos") {
    let e = Entorno.real(), t = Date()
    for r in Restos.reales(e, AppInstalada.instaladas(e)).buscar() {
        let m = Disco.Medidor(), n = r.hallazgos.filter { $0.nivel == .seguro && (e.tieneAccesoTotal || !e.estaProtegida($0.url)) }.reduce(Int64(0)) { $0 + m.medir($1.url) }
        print("\(r.app.nombre) [\(r.app.identificador)] \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file))")
        for h in r.hallazgos { print("   \(h.nivel == .seguro ? "SI" : " ?") \(h.url.path)  (\(h.motivo))") }
    }
    print(String(format: "%.1f s", Date().timeIntervalSince(t)))
    exit(0)
}
if CommandLine.arguments.contains("--punta") { puntaAPunta() } else if CommandLine.arguments.contains("--real") { revisarReal() } else { probar(); probarRestos() }
print(fallas == 0 ? "OK: \(controles) controles" : "\(fallas) fallas de \(controles)")
exit(fallas == 0 ? 0 : 1)

func puntaAPunta() {
    let fm = FileManager.default, e = Entorno.real()
    let clave = "pruebarastro" + UUID().uuidString.prefix(8).lowercased(), id = "com.\(clave).app"
    let app = e.home.appendingPathComponent("Applications/\(clave).app"), lib = e.home.appendingPathComponent("Library")
    var creados = [app] + ["Application Support/\(clave)", "Caches/\(id)", "Logs/\(clave)"].map { lib.appendingPathComponent($0) }
    for u in creados { try! fm.createDirectory(at: u, withIntermediateDirectories: true) }
    try! fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    let datos = try! PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleExecutable": "x"], format: .xml, options: 0)
    try! datos.write(to: app.appendingPathComponent("Contents/Info.plist"))
    try! fm.copyItem(atPath: "/bin/sleep", toPath: app.path + "/Contents/MacOS/x")
    let pref = lib.appendingPathComponent("Preferences/\(id).plist")
    try! datos.write(to: pref); creados.append(pref)

    let p = Process(); p.executableURL = app.appendingPathComponent("Contents/MacOS/x"); p.arguments = ["60"]; try! p.run()
    Thread.sleep(forTimeInterval: 0.5)
    let a = AppInstalada(url: app)!
    verificar(Eliminador.procesos(de: a) == [p.processIdentifier], "Detecta el proceso de la app")
    verificar(Eliminador.cerrar(a, forzar: false), "Cierra el proceso")
    let h = Buscador(entorno: e, instaladas: AppInstalada.instaladas(e)).buscar(a).filter { $0.nivel == .seguro }
    verificar(Set(h.map(\.url.path)) == Set(creados.map(\.path)), "Encuentra exactamente lo creado: \(h.map(\.url.path))")
    guard fallas == 0 else { return }
    let el = Eliminador(entorno: e), r = el.eliminar(a, h)
    verificar(r.fallos.isEmpty && r.movidos.count == creados.count, "Mueve todo: \(r.fallos)")
    for u in creados { verificar(!fm.fileExists(atPath: u.path), "Ya no está \(u.path)") }
    let v = el.vaciar(r.movidos)
    verificar(v.isEmpty, "Vacía lo movido: \(v)")
    // Lo mismo sin la app: primero esta instalada, despues solo quedan sus archivos.
    try! fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try! datos.write(to: app.appendingPathComponent("Contents/Info.plist"))
    let resto = lib.appendingPathComponent("HTTPStorages/\(id)"), ajeno = lib.appendingPathComponent("Application Support/\(clave)")
    for u in [resto, ajeno] { try! fm.createDirectory(at: u, withIntermediateDirectories: true) }
    try! datos.write(to: pref)
    func restos() -> (app: AppInstalada, hallazgos: [Hallazgo])? { Restos.reales(e, AppInstalada.instaladas(e)).buscar().first { $0.app.identificador == id } }
    verificar(restos() == nil, "Con la app en su lugar no hay restos")
    try! fm.removeItem(at: app)
    let x = restos()
    verificar(Set((x?.hallazgos ?? []).filter { $0.nivel == .seguro }.map(\.url.path)) == [resto.path, pref.path], "Restos: marca lo que lleva el identificador")
    verificar(x?.hallazgos.first { $0.url.path == ajeno.path }?.nivel == .posible, "Restos: lo que solo coincide en el nombre va sin marcar")
    if let x {
        let rr = el.eliminar(x.app, x.hallazgos)
        verificar(rr.fallos.isEmpty && rr.interrumpido == nil && rr.movidos.count == 3 && el.vaciar(rr.movidos).isEmpty, "Restos: se borran")
        verificar(restos() == nil, "Restos: no queda nada")
    }
    r.movidos.forEach { print("  \($0.origen.lastPathComponent) -> \($0.enPapelera.path)") }
}

func revisarReal() {
    let e = Entorno.real()
    let apps = AppInstalada.instaladas(e)
    let b = Buscador(entorno: e, instaladas: apps)
    var duenos: [String: String] = [:], reclamados = Set<String>()
    let detalle = CommandLine.arguments.contains("-v")
    for a in apps {
        let r = b.buscar(a)
        var admin: [String] = []
        defer { if !admin.isEmpty { print("   CLAVE\(admin.contains(a.url.lastPathComponent) ? " (la app)" : " (solo extras)"): \(admin.count) \(admin.prefix(4))") } }
        print("\(a.nombre) [\(a.identificador)]: \(r.filter { $0.nivel == .seguro }.count) seguros, \(r.filter { $0.nivel == .posible }.count) posibles")
        for h in r {
            if detalle { print("   \(h.nivel == .seguro ? "SI" : " ?") \(h.url.path)  (\(h.motivo))") }
            reclamados.insert(h.url.path)
            guard h.nivel == .seguro else { continue }
            if Eliminador.pideAdmin(h.url) { admin.append(h.url.lastPathComponent) }
            if let otro = duenos[h.url.path] { verificar(false, "\(h.url.path) lo reclaman \(otro) y \(a.nombre)") }
            duenos[h.url.path] = a.nombre
            verificar(!e.lugares.contains { $0.url.path == h.url.path }, "\(h.url.path) es una carpeta general")
            verificar(!h.url.lastPathComponent.lowercased().hasPrefix("com.apple."), "\(h.url.path) es de Apple")
        }
    }
    // Lo que nadie reclama: sirve para ver si se escapa algo de una app instalada.
    guard detalle else { return }
    for l in e.lugares where [.idYNombre, .identificador, .grupos, .launchd, .datosDeTerminal, .ocultas, .registros].contains(l.modo) && !l.url.path.hasPrefix("/var/") {
        for u in Disco.contenido(l.url) where !reclamados.contains(u.path) && !u.lastPathComponent.lowercased().contains("com.apple.")
            && (l.modo != .ocultas || u.lastPathComponent.hasPrefix(".")) && !reclamados.contains(where: { $0.hasPrefix(u.path + "/") }) {
            print("SIN DUEÑO \(u.path)")
        }
    }
}

func probar() {
    let fm = FileManager.default
    let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("traceless-pruebas-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let raiz = base.appendingPathComponent("disco"), home = raiz.appendingPathComponent("Users/prueba")
    let papelera = home.appendingPathComponent(".Trash")

    func carpeta(_ u: URL) { try! fm.createDirectory(at: u, withIntermediateDirectories: true) }
    func archivo(_ u: URL, _ t: String = "dato") { carpeta(u.deletingLastPathComponent()); try! t.write(to: u, atomically: true, encoding: .utf8) }
    func plist(_ u: URL, _ d: [String: Any]) {
        carpeta(u.deletingLastPathComponent())
        try! PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: u)
    }
    func app(_ ruta: String, _ id: String?, _ nombre: String? = nil, internos: [String] = []) {
        let u = raiz.appendingPathComponent("Applications/\(ruta).app/Contents")
        var d: [String: Any] = ["CFBundleExecutable": "Electron", "CFBundleShortVersionString": "1.0"]
        if let id { d["CFBundleIdentifier"] = id }
        if let nombre { d["CFBundleName"] = nombre }
        plist(u.appendingPathComponent("Info.plist"), d)
        archivo(u.appendingPathComponent("MacOS/Electron"))
        for i in internos { plist(u.appendingPathComponent("PlugIns/\(i).appex/Contents/Info.plist"), ["CFBundleIdentifier": i]) }
    }
    let lib = home.appendingPathComponent("Library")
    func L(_ s: String) -> URL { lib.appendingPathComponent(s) }

    app("Claude", "com.anthropic.claudefordesktop", "Claude")
    app("Claude Duet", "com.anthropic.aibo.macOS", "Aibo")
    app("Minecraft", "com.mojang.minecraftlauncher")
    app("Craft Anything", "ai.storyteller.craft-anything")
    app("CADCraft", "ai.storyteller.cadcraft")
    app("ZapFast", "me.paolino.fastsapp")
    app("Google Chrome", "com.google.Chrome", "Chrome")
    app("zoom.us", "us.zoom.xos")
    app("T3 Code (Beta)", "com.t3tools.t3code")
    app("Orca", "com.stablyai.orca", internos: ["com.stablyai.orca.widget"])
    app("Roblox", "com.roblox.RobloxPlayer")
    app("RobloxStudio", "com.Roblox.RobloxStudio")
    app("Atajo", nil)
    app("Vacia", "")
    app("Marca 2026/Marca", "com.marca.uno")
    app("Marca 2026/Otra", "com.marca.dos")
    app("Sola 2026/Sola", "com.sola.app")
    app("iMovie", "com.apple.iMovieApp")
    app("Backup", "com.ejemplo.backup", "MobileSync")
    archivo(raiz.appendingPathComponent("Applications/Orca.app/Contents/Resources/app-update.yml"), "owner: x\nupdaterCacheDirName: orca-updater\n")
    archivo(raiz.appendingPathComponent("Applications/Orca.app/Contents/Resources/bin/orca"))

    for s in ["Application Support/Claude", "Application Support/Claude-3p", "Application Support/minecraft", "Application Support/craft-anything",
              "Application Support/ai.storyteller.craft-anything", "Application Support/CADCraft", "Application Support/zapfast",
              "Application Support/me.paolino.zapfast", "Application Support/me.paolino.zapfast.run", "Application Support/Google/Chrome",
              "Application Support/Google/Chrome for Testing", "Application Support/Google/Earth", "Application Support/orca", "Application Support/Roblox",
              "Application Support/MobileSync", "Application Support/com.apple.TCC", "Caches/com.stablyai.orca", "Caches/com.stablyai.orca.ShipIt",
              "Caches/com.stablyai.orcalandia", "Caches/orca-updater", "Caches/Google/Chrome", "Containers/com.stablyai.orca.widget",
              "Group Containers/ABCDE12345.com.stablyai.orca", "Group Containers/ABCDE12345.com.otra.cosa", "HTTPStorages/com.stablyai.orca",
              "Application Support/ZoomUpdater", "Application Support/t3code-v2", "Caches/com.roblox.RobloxPlayerChannel", "Logs/DiagnosticReports", "Preferences/ByHost", "LaunchAgents", "Application Support/CrashReporter"] { carpeta(L(s)); archivo(L(s + "/x")) }
    for s in ["Preferences/com.stablyai.orca.plist", "Preferences/ByHost/com.stablyai.orca.ShipIt.00000000-1111-2222-3333-444444444444.plist",
              "Preferences/com.google.Chrome.plist", "Preferences/com.google.chrome.for.testing.plist", "Preferences/com.google.antigravity.plist",
              "Logs/Orca.log.old.1", "Logs/DiagnosticReports/Orca-2026-01-02-101010.ips", "Logs/DiagnosticReports/Orcade-2026-01-02-101010.ips",
              "Application Support/CrashReporter/Orca_00000000-1111-2222-3333-444444444444.plist"] { archivo(L(s)) }
    let orcaApp = raiz.appendingPathComponent("Applications/Orca.app")
    plist(L("LaunchAgents/net.rara.tarea.plist"), ["Label": "net.rara.tarea", "ProgramArguments": [orcaApp.path + "/Contents/MacOS/Electron"]])
    plist(L("LaunchAgents/net.ajena.plist"), ["Label": "net.ajena", "ProgramArguments": [orcaApp.path + "2/x"]])
    archivo(home.appendingPathComponent(".orca/modelos")); archivo(home.appendingPathComponent(".claude/ajustes")); archivo(home.appendingPathComponent(".ssh/id"))
    archivo(home.appendingPathComponent(".local/bin/claude")); archivo(home.appendingPathComponent("Documents/Orca/mio.txt"))
    carpeta(raiz.appendingPathComponent("usr/local/bin")); carpeta(raiz.appendingPathComponent("opt/homebrew/Caskroom/orca/1.0")); carpeta(papelera)
    let comando = raiz.appendingPathComponent("usr/local/bin/orca")
    try! fm.createSymbolicLink(atPath: comando.path, withDestinationPath: orcaApp.path + "/Contents/Resources/bin/orca")
    try! fm.createSymbolicLink(atPath: raiz.path + "/opt/homebrew/Caskroom/orca/1.0/Orca.app", withDestinationPath: orcaApp.path)

    let e = Entorno(home: home, raiz: raiz, cacheUsuario: nil, temporalesUsuario: nil)
    let apps = AppInstalada.instaladas(e)
    let b = Buscador(entorno: e, instaladas: apps, recibos: { _ in [] })
    func una(_ n: String) -> AppInstalada { apps.first { $0.nombre == n }! }
    func nivel(_ n: String, _ u: URL) -> Nivel? { b.buscar(una(n)).first { $0.url.path == u.path }?.nivel }

    // Orca: todo lo suyo
    let orca = b.buscar(una("Orca"))
    let suyo = ["Application Support/orca", "Caches/com.stablyai.orca", "Caches/com.stablyai.orca.ShipIt", "Caches/orca-updater", "Containers/com.stablyai.orca.widget",
                "Group Containers/ABCDE12345.com.stablyai.orca", "HTTPStorages/com.stablyai.orca", "Preferences/com.stablyai.orca.plist",
                "Preferences/ByHost/com.stablyai.orca.ShipIt.00000000-1111-2222-3333-444444444444.plist", "Logs/Orca.log.old.1",
                "Logs/DiagnosticReports/Orca-2026-01-02-101010.ips", "Application Support/CrashReporter/Orca_00000000-1111-2222-3333-444444444444.plist",
                "LaunchAgents/net.rara.tarea.plist"].map(L) + [orcaApp, comando, raiz.appendingPathComponent("opt/homebrew/Caskroom/orca")]
    for u in suyo { verificar(orca.first { $0.url.path == u.path }?.nivel == .seguro, "Orca debe incluir \(u.path)") }
    verificar(orca.filter { $0.nivel == .seguro }.count == suyo.count, "Orca no debe marcar nada de más: \(orca.filter { h in h.nivel == .seguro && !suyo.contains { $0.path == h.url.path } }.map(\.url.path))")
    verificar(nivel("Orca", home.appendingPathComponent(".orca")) == .posible, "~/.orca se ofrece sin marcar")
    verificar(nivel("Orca", L("Caches/com.stablyai.orcalandia")) == .posible, "Mismo fabricante, sin marcar")
    for s in ["LaunchAgents/net.ajena.plist", "Logs/DiagnosticReports/Orcade-2026-01-02-101010.ips"] {
        verificar(nivel("Orca", L(s)) == nil, "Orca no debe ofrecer \(s)")
    }

    // Trampas
    verificar(nivel("Claude", L("Application Support/Claude")) == .seguro, "Claude: su carpeta")
    verificar(nivel("Claude", L("Application Support/Claude-3p")) == .posible, "Claude-3p sin marcar")
    verificar(nivel("Claude", home.appendingPathComponent(".claude")) == .posible, "~/.claude sin marcar")
    verificar(b.buscar(una("Claude")).first { $0.url.lastPathComponent == ".claude" }?.motivo.hasPrefix("Ojo") == true, "~/.claude avisa del comando")
    verificar(nivel("Claude Duet", L("Application Support/Claude")) == nil, "Claude Duet no toca Claude")
    verificar(nivel("Craft Anything", L("Application Support/minecraft")) == nil, "Craft no es Minecraft")
    verificar(nivel("Craft Anything", L("Application Support/CADCraft")) == nil, "Craft no es CADCraft")
    verificar(nivel("CADCraft", L("Application Support/ai.storyteller.craft-anything")) == nil, "mismo fabricante, otra app")
    verificar(nivel("Craft Anything", L("Application Support/craft-anything")) == .seguro, "Craft Anything: su carpeta")
    verificar(nivel("ZapFast", L("Application Support/me.paolino.zapfast")) == .seguro, "ZapFast con otro identificador")
    verificar(nivel("ZapFast", L("Application Support/me.paolino.zapfast.run")) == .posible, "ZapFast run sin marcar")
    verificar(nivel("Google Chrome", L("Application Support/Google/Chrome")) == .seguro, "Chrome dentro de Google")
    verificar(nivel("Google Chrome", L("Caches/Google/Chrome")) == .seguro, "Caché de Chrome")
    verificar(nivel("Google Chrome", L("Application Support/Google")) == nil, "La carpeta Google entera no")
    verificar(nivel("Google Chrome", L("Application Support/Google/Earth")) == nil, "Google Earth no")
    verificar(nivel("Google Chrome", L("Preferences/com.google.chrome.for.testing.plist")) != .seguro, "Chrome for Testing es otra app")
    verificar(nivel("Google Chrome", L("Preferences/com.google.antigravity.plist")) != .seguro, "Antigravity es otra app")
    verificar(nivel("Roblox", L("Application Support/Roblox")) == .posible, "Carpeta compartida con Roblox Studio")
    verificar(nivel("Backup", L("Application Support/MobileSync")) == nil, "Los backups del iPhone no se tocan")
    verificar(nivel("zoom.us", L("Application Support/ZoomUpdater")) == .posible, "ZoomUpdater sin marcar")
    verificar(nivel("T3 Code (Beta)", L("Application Support/t3code-v2")) == .posible, "t3code-v2 sin marcar")
    verificar(nivel("Roblox", L("Caches/com.roblox.RobloxPlayerChannel")) == .posible, "RobloxPlayerChannel sin marcar")
    verificar(nivel("RobloxStudio", L("Caches/com.roblox.RobloxPlayerChannel")) == nil, "RobloxPlayerChannel no es de Studio")
    for n in ["Atajo", "Vacia"] { verificar(b.buscar(una(n)).count == 1, "\(n): sin identificador, solo la app") }
    verificar(b.buscar(una("iMovie")).isEmpty, "Apps de Apple no")
    verificar(nivel("Marca", raiz.appendingPathComponent("Applications/Marca 2026")) == nil, "Carpeta con otra app no se ofrece")
    verificar(nivel("Sola", raiz.appendingPathComponent("Applications/Sola 2026")) == .seguro, "Carpeta con una sola app")
    var dueno: [String: String] = [:]
    for a in apps { for h in b.buscar(a) where h.nivel == .seguro {
        verificar(dueno[h.url.path] == nil, "\(h.url.path) con dos dueños"); dueno[h.url.path] = a.nombre
    } }

    // Guardia: aunque el buscador se equivoque
    let g = Guardia(entorno: e, app: una("Orca"))
    func rechaza(_ u: URL) { verificar((try? g.validar(u)) == nil, "La guardia debe rechazar \(u.path)") }
    [home, lib, L("Caches"), L("Application Support"), L("Logs/DiagnosticReports"), L("Preferences/ByHost"), L("Application Support/CrashReporter"),
     L("Application Support/com.apple.TCC"), home.appendingPathComponent("Documents"), home.appendingPathComponent("Documents/Orca"),
     home.appendingPathComponent(".ssh"), home.appendingPathComponent(".config"), URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/System/Library"),
     URL(fileURLWithPath: "/etc/hosts"), raiz.appendingPathComponent("Applications"), raiz.appendingPathComponent("Applications/Claude.app"),
     raiz.appendingPathComponent("Applications/Marca 2026"), URL(fileURLWithPath: L("Caches").path + "/../Preferences"), L("Caches/no-existe")].forEach(rechaza)
    try! fm.createSymbolicLink(atPath: L("Caches/escape").path, withDestinationPath: home.path + "/Documents")
    rechaza(L("Caches/escape/Orca"))
    verificar((try? g.validar(L("Caches/escape")))?.path == Disco.real(L("Caches"))! + "/escape", "Un enlace se mueve como enlace, no su destino")

    // Medicion: un clon no suma dos veces
    let grande = L("medir/a.bin")
    carpeta(L("medir")); try! Data(count: 3_000_000).write(to: grande)
    let solo = Disco.Medidor().medir(L("medir"))
    try! fm.copyItem(at: grande, to: L("medir/clon.bin")); try! fm.linkItem(at: grande, to: L("medir/duro.bin"))
    verificar(solo >= 3_000_000 && Disco.Medidor().medir(L("medir")) == solo, "Los clones se cuentan una vez")

    // Borrado
    func operaciones(_ admin: @escaping ([String], [String], [URL], URL) -> Operaciones.Admin = { _, _, _, _ in .listo },
                     falla: String? = nil) -> Operaciones {
        Operaciones(aPapelera: { u in
            if u.lastPathComponent == falla { throw ErrorDeGuardia(description: "simulado") }
            let d = papelera.appendingPathComponent(UUID().uuidString.prefix(6) + " " + u.lastPathComponent)
            try fm.moveItem(at: u, to: d); return d
        }, comoAdmin: admin, carpetaPapelera: papelera, carpetaDePaso: base, limpiarSistema: { _, _ in })
    }
    let sinMover = Eliminador(entorno: e, operaciones: operaciones(falla: "Orca.app")).eliminar(una("Orca"), orca)
    verificar(sinMover.interrumpido != nil && sinMover.movidos.isEmpty && Disco.existe(L("Application Support/orca")), "Si la app no se mueve, los datos quedan")
    // La app necesita contraseña (carpeta sin permiso de escritura) y se cancela: no se toca nada.
    let carpetaApps = raiz.appendingPathComponent("Applications").path
    chmod(carpetaApps, 0o555)
    verificar(Eliminador.pideAdmin(orcaApp), "App en carpeta protegida pide contraseña")
    let sinClave = Eliminador(entorno: e, operaciones: operaciones({ _, _, _, _ in .cancelado })).eliminar(una("Orca"), orca)
    verificar(sinClave.interrumpido != nil && sinClave.movidos.isEmpty && Disco.existe(L("Application Support/orca")), "Contraseña cancelada con app protegida: no se toca nada")
    chmod(carpetaApps, 0o755)

    let recibo = Hallazgo(url: L("x"), categoria: .recibos, nivel: .seguro, motivo: "", accion: .olvidarRecibo("a.b"))
    // Solo un comando de /usr/local/bin necesita contraseña y se cancela: el resto se desinstala igual.
    let bin = raiz.appendingPathComponent("usr/local/bin").path
    let soloCache = b.buscar(una("Craft Anything"))
    try! fm.createSymbolicLink(atPath: bin + "/craft", withDestinationPath: raiz.path + "/Applications/Craft Anything.app/Contents/MacOS/Electron")
    let conComando = b.buscar(una("Craft Anything"))
    verificar(conComando.count == soloCache.count + 1, "Encuentra el comando de terminal")
    chmod(bin, 0o555)
    let parcial = Eliminador(entorno: e, operaciones: operaciones({ _, _, _, _ in .cancelado })).eliminar(una("Craft Anything"), conComando + [recibo])
    chmod(bin, 0o755)
    verificar(parcial.interrumpido == nil && parcial.movidos.count == soloCache.count && parcial.fallos.map(\.url.lastPathComponent) == ["craft"], "Contraseña cancelada por un comando: el resto se borra")
    verificar(Eliminador(entorno: e, operaciones: operaciones()).vaciar(parcial.movidos).isEmpty, "Vaciar lo parcial")

    let antes = Set(fm.enumerator(atPath: raiz.path)!.compactMap { $0 as? String })
    let el = Eliminador(entorno: e, operaciones: operaciones())
    let res = el.eliminar(una("Orca"), orca.filter { $0.nivel == .seguro })
    verificar(res.fallos.isEmpty && res.movidos.count == suyo.count, "Se movió todo: \(res.fallos)")
    for u in suyo { verificar(!Disco.existe(u), "Ya no está \(u.path)") }
    let despues = Set(fm.enumerator(atPath: raiz.path)!.compactMap { $0 as? String })
    let ajenos = antes.subtracting(despues).filter { r in !suyo.contains { ($0.path + "/").hasPrefix(raiz.path + "/" + r + "/") || (raiz.path + "/" + r).hasPrefix($0.path + "/") } }
    verificar(ajenos.isEmpty, "No desapareció nada ajeno: \(ajenos)")
    archivo(papelera.appendingPathComponent("foto-ajena.jpg"))
    verificar(!el.vaciar([Movido(origen: home, enPapelera: home.appendingPathComponent("Documents"))]).isEmpty, "Vaciar solo actúa en la Papelera")
    verificar(el.vaciar(res.movidos).isEmpty, "Vaciar lo movido")
    verificar(Disco.contenido(papelera).map(\.lastPathComponent) == ["foto-ajena.jpg"], "El resto de la Papelera queda")
    verificar(Disco.existe(home.appendingPathComponent("Documents/Orca/mio.txt")), "Los documentos quedan")

    // El guion de administrador, sin privilegios, con nombres hostiles
    let b2 = URL(fileURLWithPath: Disco.real(base)!)
    func sh(_ mover: [URL], _ paso: URL) { Proceso.correr("/bin/sh", ["-c"] + Administrador.argumentos([], [], mover, paso)) }
    let raro = b2.appendingPathComponent("a'b \"c\" $(touch hack);x"), p1 = b2.appendingPathComponent("paso '1'")
    archivo(raro)
    sh([raro], p1)
    verificar(Disco.existe(p1.appendingPathComponent("0/" + raro.lastPathComponent)) && !Disco.existe(raro) && !Disco.existe(b2.appendingPathComponent("hack")), "Guion con comillas y comandos en el nombre")
    // Si la app no se puede mover, el guion no sigue con el resto.
    let fija = b2.appendingPathComponent("fija/X.app"), otro = b2.appendingPathComponent("otro")
    carpeta(fija); archivo(otro); chmod(fija.deletingLastPathComponent().path, 0o555)
    sh([fija, otro], b2.appendingPathComponent("p2"))
    chmod(fija.deletingLastPathComponent().path, 0o755)
    verificar(Disco.existe(fija) && Disco.existe(otro), "Guion: si la app falla, se corta")
    // Una carpeta cambiada por un enlace despues de validar: no se toca el destino.
    let victima = b2.appendingPathComponent("victima/dato"), trampa = b2.appendingPathComponent("trampa")
    archivo(victima)
    try! fm.createSymbolicLink(at: trampa, withDestinationURL: victima.deletingLastPathComponent())
    sh([trampa.appendingPathComponent("dato")], b2.appendingPathComponent("p3"))
    verificar(Disco.existe(victima), "Guion: no sigue una carpeta cambiada por un enlace")
    // Si alguien ya creo la carpeta de paso, no se usa.
    carpeta(b2.appendingPathComponent("p4"))
    sh([otro], b2.appendingPathComponent("p4"))
    verificar(Disco.existe(otro), "Guion: no usa una carpeta de paso ajena")
    // Los enlaces duros no cambian de dueño.
    let filtro = Proceso.correr("/usr/bin/find", ["-P", L("medir").path, "-xdev", "(", "-type", "d", "-o", "-links", "1", ")"]).salida
    verificar(filtro.contains("clon.bin") && !filtro.contains("duro.bin"), "Guion: el filtro saltea enlaces duros")
    verificar(Administrador.guion.contains("-xdev '(' -type d -o -links 1 ')' -exec /usr/sbin/chown -h"), "Guion: usa ese filtro")

    // Mismo camino que en la realidad (osascript, carpeta de paso y Papelera), pero sin pedir contraseña.
    let guion = Administrador.applescript.replacingOccurrences(of: " with prompt (item 1 of argv) with administrator privileges", with: "")
    verificar(!guion.contains("administrator"), "La prueba no pide contraseña")
    chmod(carpetaApps + "/ZapFast.app", 0o755)
    let zap = b.buscar(una("ZapFast")).filter { $0.nivel == .seguro }
    let simulado = operaciones({ t, r, m, paso in
        chmod(carpetaApps, 0o755) // hace de root
        let x = Proceso.correr("/usr/bin/osascript", ["-e", guion, "aviso con \" & (do shell script \"false\") & \""] + Administrador.argumentos(t, r, m, paso))
        return x.codigo == 0 ? .listo : .error(x.error)
    })
    chmod(carpetaApps, 0o555)
    let conClave = Eliminador(entorno: e, operaciones: simulado).eliminar(una("ZapFast"), zap)
    chmod(carpetaApps, 0o755)
    verificar(conClave.interrumpido == nil && conClave.fallos.isEmpty && conClave.movidos.count == zap.count, "Camino con contraseña completo: \(conClave)")
    verificar(!Disco.contenido(base).contains { $0.lastPathComponent.hasPrefix("traceless-") }, "No queda la carpeta de paso")
    verificar(el.vaciar(conClave.movidos).isEmpty, "Vaciar lo movido con contraseña")
}

func probarRestos() {
    let fm = FileManager.default
    let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("traceless-restos-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let home = base.appendingPathComponent("Users/prueba")
    func L(_ s: String) -> URL { home.appendingPathComponent("Library/" + s) }
    func crear(_ u: URL) { try! fm.createDirectory(at: u, withIntermediateDirectories: true) }
    func plist(_ u: URL, _ d: [String: Any]) {
        crear(u.deletingLastPathComponent())
        try! PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: u)
    }
    func app(_ n: String, _ id: String) { plist(base.appendingPathComponent("Applications/\(n).app/Contents/Info.plist"), ["CFBundleIdentifier": id]) }
    app("Dia", "company.thebrowser.dia"); app("Orca", "com.stablyai.orca"); app("Editor", "com.suite.editor"); app("Nombre", "net.nuevo.nombre")

    let p = "Preferences/", a = "Application Support/", h = "HTTPStorages/", c = "Containers/"
    for s in [
        // Se fueron
        h + "com.tunnelbear.mac.TunnelBear", a + "TunnelBear", c + "com.parallels.desktop.appstore", c + "com.parallels.desktop.console.Mail", c + "com.parallels.xpcmounter",
        a + "Arc", h + "company.thebrowser.Browser", "Caches/company.thebrowser.browser.helper", a + "com.operasoftware.Opera",
        h + "org.dos.uno", h + "org.dos.dos",
        // Siguen en la Mac
        h + "com.stablyai.orca", h + "com.stablyai.orca.helper", h + "com.externa.Juego", h + "com.registrada.App", h + "org.madre.Hija", h + "viejo.id.nombre",
        // No son apps, o no se puede saber
        a + "com.vercel.cli", h + "com.suite.componente", h + "com.servicio.panel", a + "Carpeta suelta", h + "com.segment.storage.abc", "Caches/com.solo.cache",
        c + "3F2504E0-4F89-11D3-9A0C-0305E82C3301",
        // Comando de terminal
        a + "ai.codigo.desktop",
    ] { crear(L(s)) }
    for s in ["com.tunnelbear.mac.TunnelBear", "group.com.apple.mail", "systemgroup.com.apple.icloud.x", "com.apple.dock", "net.java.openjdk.cmd", "ai.codigo.desktop"] { plist(L(p + s + ".plist"), [:]) }
    for s in ["Documents/Arc", ".codigo/bin/codigo", "programas/panel"] { crear(home.appendingPathComponent(s)) }
    plist(L("LaunchAgents/com.servicio.otro.plist"), ["Label": "com.servicio.otro", "ProgramArguments": [home.path + "/programas/panel"]])
    plist(L("LaunchAgents/com.mia.tarea.plist"), ["Label": "com.mia.tarea", "ProgramArguments": ["/no/existe"]])

    let e = Entorno(home: home, raiz: base, cacheUsuario: nil, temporalesUsuario: nil)
    func buscar(_ afuera: Set<String> = ["com.externa.juego", "org.madre.Hija.Ayudante", "company.thebrowser.browser.helper"]) -> [(app: AppInstalada, hallazgos: [Hallazgo])] {
        Restos(entorno: e, instaladas: AppInstalada.instaladas(e), deAfuera: afuera, registrada: { $0 == "com.registrada.App" }).buscar()
    }
    let r = buscar()
    func de(_ n: String, _ x: Nivel) -> Set<String> {
        Set((r.first { $0.app.nombre == n }?.hallazgos ?? []).filter { $0.nivel == x }.map { $0.url.path.replacingOccurrences(of: home.path + "/", with: "").replacingOccurrences(of: "Library/", with: "") })
    }
    verificar(r.map(\.app.nombre).sorted() == ["Arc", "Codigo", "Dos", "Opera", "Parallels", "TunnelBear", "Uno"], "Restos: solo las que se fueron: \(r.map(\.app.nombre))")
    verificar(de("TunnelBear", .seguro) == [h + "com.tunnelbear.mac.TunnelBear", p + "com.tunnelbear.mac.TunnelBear.plist"], "TunnelBear: por identificador")
    verificar(de("TunnelBear", .posible) == [a + "TunnelBear"], "TunnelBear: por nombre, sin marcar")
    verificar(de("Parallels", .seguro).count == 3, "Parallels: junta sus componentes: \(de("Parallels", .seguro))")
    verificar(de("Arc", .seguro) == [a + "Arc", h + "company.thebrowser.Browser"], "Arc: sin lo que usa Dia: \(de("Arc", .seguro))")
    verificar(de("Codigo", .seguro).isEmpty && de("Codigo", .posible).contains(p + "ai.codigo.desktop.plist"), "Con un comando de terminal del mismo nombre no se marca nada")
    let todo = r.flatMap(\.hallazgos)
    verificar(!todo.contains { Texto.esDeApple($0.url.lastPathComponent) }, "Restos: nada de Apple")
    verificar(!todo.contains { $0.url.path.contains("/Documents/") }, "Restos: nada de Documentos")
    verificar(Set(todo.filter { $0.nivel == .seguro }.map(\.url)).count == todo.filter { $0.nivel == .seguro }.count, "Restos: ninguno con dos dueños")
    verificar(!buscar(["com.tunnelbear.mac.TunnelBear"]).contains { $0.app.nombre == "TunnelBear" }, "Si la app está en otro disco, no hay restos")
    app("TunnelBear", "com.tunnelbear.mac.TunnelBear")
    verificar(!buscar().contains { $0.app.nombre == "TunnelBear" }, "Si se reinstala, deja de aparecer")

    if let arc = r.first(where: { $0.app.nombre == "Arc" }) {
        let g = Guardia(entorno: e, app: arc.app)
        for u in [L("Preferences/group.com.apple.mail.plist"), L("Application Support"), home.appendingPathComponent("Documents/Arc"), base.appendingPathComponent("Applications/Dia.app")] {
            verificar((try? g.validar(u)) == nil, "Restos: la guardia rechaza \(u.path)")
        }
        let papelera = home.appendingPathComponent(".Trash"); crear(papelera)
        let ops = Operaciones(aPapelera: { u in let d = papelera.appendingPathComponent(UUID().uuidString); try fm.moveItem(at: u, to: d); return d },
                              comoAdmin: { _, _, _, _ in .cancelado }, carpetaPapelera: papelera, carpetaDePaso: base, limpiarSistema: { _, _ in })
        let x = Eliminador(entorno: e, operaciones: ops).eliminar(arc.app, arc.hallazgos.filter { $0.nivel == .seguro })
        verificar(x.interrumpido == nil && x.fallos.isEmpty && x.movidos.count == 2, "Restos: se mueven a la Papelera: \(x)")
        verificar(Disco.existe(L("Caches/company.thebrowser.browser.helper")) && Disco.existe(home.appendingPathComponent("Documents/Arc")), "Restos: lo de Dia y los documentos quedan")
        verificar(!buscar().contains { $0.app.nombre == "Arc" }, "Restos: Arc ya no aparece")
    }
}
