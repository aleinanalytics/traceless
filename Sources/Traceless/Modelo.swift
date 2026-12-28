import SwiftUI
import Motor

/// Una linea de la lista. Agrupa cuando hay decenas de temporales iguales en la misma carpeta.
struct Fila: Identifiable {
    let hallazgos: [Hallazgo]
    var id: String { hallazgos[0].id }
    var primero: Hallazgo { hallazgos[0] }
    var titulo: String {
        if case .olvidarRecibo(let p) = primero.accion { return p }
        return hallazgos.count == 1 ? primero.url.lastPathComponent : String(localized: "\(hallazgos.count) archivos temporales")
    }
    @MainActor var carpeta: String {
        let p = primero.url.deletingLastPathComponent().path
        #if DEBUG
        if let d = Modelo.demo?.path { return p.replacingOccurrences(of: d + "/Users/demo", with: "~").replacingOccurrences(of: d, with: "") }
        #endif
        return (p as NSString).abbreviatingWithTildeInPath
    }
}

struct Informe: Identifiable {
    let id = UUID()
    let app: AppInstalada
    var resultado: Resultado
    var espacio: Int64
    var liberado = false
}

@MainActor @Observable
final class Modelo {
    enum Vista { case instaladas, restos }

    enum Orden: CaseIterable {
        case nombre, tamano
        var titulo: LocalizedStringKey { self == .nombre ? "Nombre" : "Tamaño" }
    }

    #if DEBUG
    /// Mac de mentira para capturas y videos: ni la lista ni el borrado tocan la de verdad.
    static let demo = ProcessInfo.processInfo.environment["TRACELESS_DEMO"].map { URL(fileURLWithPath: $0) }
    let entorno = demo.map { Entorno(home: $0.appendingPathComponent("Users/demo"), raiz: $0, cacheUsuario: nil, temporalesUsuario: nil) } ?? .real()
    let operaciones = demo.map { raiz in
        let papelera = raiz.appendingPathComponent("Users/demo/.Trash")
        return Operaciones(aPapelera: { u in
            let d = papelera.appendingPathComponent("\(UUID().uuidString.prefix(6)) \(u.lastPathComponent)")
            try FileManager.default.moveItem(at: u, to: d)
            Thread.sleep(forTimeInterval: 0.06)
            return d
        }, comoAdmin: { _, _, _, _ in .cancelado }, carpetaPapelera: papelera, limpiarSistema: { _, _ in })
    }
    #else
    let entorno = Entorno.real()
    let operaciones: Operaciones? = nil
    #endif
    var vista = Vista.instaladas {
        didSet {
            guard vista != oldValue else { return }
            elegida = nil
            if vista == .restos && !restosListos { cargarRestos() }
        }
    }
    var apps: [AppInstalada] = []
    /// Apps que ya no estan pero dejaron archivos.
    var restos: [AppInstalada] = []
    var restosListos = false
    private var hallazgosDeRestos: [String: [Hallazgo]] = [:]
    var pesoApps: [String: Int64] = [:]
    var filtro = ""
    var orden = Orden.nombre
    var elegida: AppInstalada? { didSet { if elegida != oldValue { buscar() } } }

    var hallazgos: [Hallazgo] = []
    var filas: [Fila] = []
    var pesos: [String: Int64] = [:]
    var marcados = Set<String>()
    var buscando = false
    var midiendo = false

    var accesoTotal = true
    var trabajando: String?
    var preguntarForzar = false
    var informe: Informe?

    /// Apps soltadas en la ventana que no estan en Aplicaciones.
    private var sueltas: [AppInstalada] = []
    private var tareaBusqueda: Task<Void, Never>?
    private var tareaPesos: Task<Void, Never>?
    private var tareaRestos: Task<Void, Never>?

    var visibles: [AppInstalada] {
        let todas = vista == .instaladas ? apps : restos
        let l = filtro.isEmpty ? todas : todas.filter { $0.nombre.localizedStandardContains(filtro) || $0.identificador.localizedStandardContains(filtro) }
        return orden == .nombre ? l : l.sorted { (pesoApps[$0.id] ?? -1) > (pesoApps[$1.id] ?? -1) }
    }
    var elegidos: [Hallazgo] { hallazgos.filter { marcados.contains($0.id) } }
    var pesoElegido: Int64 { elegidos.reduce(0) { $0 + (pesos[$1.id] ?? 0) } }
    var dudososMarcados: Int { elegidos.filter { $0.nivel == .posible }.count }

    func peso(_ f: Fila) -> Int64? {
        let p = f.hallazgos.compactMap { pesos[$0.id] }
        return p.count == f.hallazgos.count ? p.reduce(0, +) : nil
    }

    var hayAcceso: Bool {
        #if DEBUG
        if Self.demo != nil { return true }
        #endif
        return entorno.tieneAccesoTotal
    }

    func cargar() {
        accesoTotal = hayAcceso
        let e = entorno, propia = Bundle.main.bundleIdentifier
        tareaPesos?.cancel()
        tareaPesos = Task {
            let l = await Task.detached { AppInstalada.instaladas(e).filter { !$0.esDeApple && $0.identificador != propia } }.value
            guard !Task.isCancelled else { return }
            sueltas.removeAll { l.contains($0) || !FileManager.default.fileExists(atPath: $0.url.path) }
            apps = l + sueltas
            if let x = elegida, !x.desinstalada, !apps.contains(x) { elegida = nil }
            for a in apps where pesoApps[a.id] == nil {
                if Task.isCancelled { return }
                pesoApps[a.id] = await Task.detached(priority: .utility) { Disco.Medidor().medir(a.url) }.value
            }
        }
    }

    nonisolated private static func buscarRestos(_ e: Entorno, demo: Bool) -> [(app: AppInstalada, hallazgos: [Hallazgo])] {
        let l = AppInstalada.instaladas(e)
        return (demo ? Restos(entorno: e, instaladas: l, deAfuera: [], registrada: { _ in false }) : .reales(e, l)).buscar()
    }

    private var esDemo: Bool {
        #if DEBUG
        return Self.demo != nil
        #else
        return false
        #endif
    }

    func cargarRestos() {
        tareaRestos?.cancel()
        let e = entorno, d = esDemo, conPermiso = hayAcceso
        tareaRestos = Task {
            let r = await Task.detached(priority: .userInitiated) { Self.buscarRestos(e, demo: d) }.value
            guard !Task.isCancelled else { return }
            hallazgosDeRestos = Dictionary(uniqueKeysWithValues: r.map { ($0.app.id, $0.hallazgos) })
            restos = r.map(\.app)
            restosListos = true
            if let x = elegida, x.desinstalada { if restos.contains(x) { buscar() } else { elegida = nil } }
            for (a, h) in r {
                if Task.isCancelled { return }
                let l = h.filter { $0.nivel == .seguro && (conPermiso || !e.estaProtegida($0.url)) }.map(\.url)
                let p = l.isEmpty ? nil : await Task.detached(priority: .utility) {
                    let m = Disco.Medidor()
                    return l.reduce(Int64(0)) { $0 + m.medir($1) }
                }.value
                // Sin permiso, "0" quiere decir que no se pudo medir.
                pesoApps[a.id] = p == 0 && !conPermiso ? nil : p
            }
        }
    }

    func recargar() {
        cargar()
        if restosListos { cargarRestos() }
        buscar()
    }

    func buscar() {
        tareaBusqueda?.cancel()
        hallazgos = []; filas = []; pesos = [:]; marcados = []; midiendo = false
        guard let app = elegida else { buscando = false; return }
        buscando = true
        let e = entorno, conPermiso = accesoTotal, yaBuscados = app.desinstalada ? hallazgosDeRestos[app.id] ?? [] : nil
        tareaBusqueda = Task {
            // Se relee todo lo instalado: comparar con las demas apps es lo que evita borrar algo ajeno.
            let r = if let yaBuscados { yaBuscados } else {
                await Task.detached(priority: .userInitiated) {
                    Buscador(entorno: e, instaladas: AppInstalada.instaladas(e)).buscar(app)
                }.value
            }
            guard !Task.isCancelled else { return }
            hallazgos = r
            filas = Self.agrupar(r)
            marcados = Set(r.filter { $0.nivel == .seguro }.map(\.id))
            buscando = false
            midiendo = true
            let m = Disco.Medidor()
            for h in r {
                // Sin el permiso, medir estas carpetas abre un cartel de macOS por cada una.
                if !conPermiso && e.estaProtegida(h.url) { continue }
                let t = Task.detached(priority: .userInitiated) { m.medir(h.url) { Task.isCancelled } }
                let p = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
                guard !Task.isCancelled else { return }
                pesos[h.id] = p
            }
            midiendo = false
        }
    }

    static func agrupar(_ r: [Hallazgo]) -> [Fila] {
        var filas: [Fila] = []
        for c in Categoria.allCases {
            let grupos = Dictionary(grouping: r.filter { $0.categoria == c }) { "\($0.nivel.rawValue) \($0.url.deletingLastPathComponent().path)" }
            for (_, g) in grupos.sorted(by: { $0.key < $1.key }) {
                if c == .cache && g.count > 8 { filas.append(Fila(hallazgos: g)) } else { filas += g.map { Fila(hallazgos: [$0]) } }
            }
        }
        return filas
    }

    func alternar(_ f: Fila, _ si: Bool) {
        let ids = f.hallazgos.map(\.id)
        if si { marcados.formUnion(ids) } else { marcados.subtract(ids) }
    }

    /// App soltada en la ventana: sirve para las que no estan en Aplicaciones.
    func soltar(_ u: URL) -> Bool {
        guard let a = AppInstalada(url: u), !a.esDeApple, a.identificador != Bundle.main.bundleIdentifier else { return false }
        vista = .instaladas
        if !apps.contains(a) { sueltas.append(a); apps.append(a) }
        elegida = a
        return true
    }

    func eliminar(forzar: Bool = false) {
        guard let app = elegida, trabajando == nil else { return }
        if app.desinstalada { eliminarRestos(app); return }
        let lista = elegidos, e = entorno, o = operaciones
        trabajando = String(localized: "Cerrando \(app.nombre)")
        Task {
            guard await Task.detached(operation: { Eliminador.cerrar(app, forzar: forzar) }).value else {
                trabajando = nil
                preguntarForzar = true
                return
            }
            await mover(app, lista, e, o)
            cargar()
            // Lo que quedo sin marcar puede ser ahora un resto.
            if restosListos { cargarRestos() }
            if informe?.resultado.interrumpido != nil { buscar() }
        }
    }

    private func mover(_ app: AppInstalada, _ lista: [Hallazgo], _ e: Entorno, _ o: Operaciones?) async {
        let r = await Task.detached { [self] in
            Eliminador(entorno: e, operaciones: o).eliminar(app, lista) { t in Task { @MainActor in if self.trabajando != nil { self.trabajando = t } } }
        }.value
        trabajando = nil
        informe = Informe(app: app, resultado: r, espacio: r.movidos.reduce(Int64(0)) { $0 + (pesos[$1.origen.path] ?? 0) })
        pesoApps[app.id] = nil
    }

    private func eliminarRestos(_ app: AppInstalada) {
        let marcados = marcados, e = entorno, o = operaciones, d = esDemo
        trabajando = String(localized: "Comprobando que \(app.nombre) no esté en la Mac")
        Task {
            // Pudo volver a instalarse, o conectarse el disco donde estaba, desde que se armo la lista.
            let ahora = await Task.detached { Self.buscarRestos(e, demo: d) }.value.first { $0.app == app }?.hallazgos ?? []
            let lista = ahora.filter { marcados.contains($0.id) }
            if lista.isEmpty {
                trabajando = nil
                var r = Resultado()
                r.interrumpido = String(localized: "\(app.nombre) volvió a estar en la Mac, o sus restos ya no están. No se borró nada.")
                informe = Informe(app: app, resultado: r, espacio: 0)
            } else { await mover(app, lista, e, o) }
            cargarRestos()
        }
    }

    func liberar() {
        guard let i = informe, trabajando == nil else { return }
        trabajando = String(localized: "Borrando para siempre")
        let e = entorno, o = operaciones
        Task {
            let f = await Task.detached { Eliminador(entorno: e, operaciones: o).vaciar(i.resultado.movidos) }.value
            trabajando = nil
            informe?.liberado = f.isEmpty
            informe?.resultado.fallos += f
        }
    }
}

extension Int64 {
    var legible: String { self == 0 ? "0 kB" : formatted(.byteCount(style: .file)) }
}
