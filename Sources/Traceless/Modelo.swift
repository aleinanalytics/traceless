import SwiftUI
import Motor

/// Una linea de la lista. Agrupa cuando hay decenas de temporales iguales en la misma carpeta.
struct Fila: Identifiable {
    let hallazgos: [Hallazgo]
    var id: String { hallazgos[0].id }
    var primero: Hallazgo { hallazgos[0] }
    var titulo: String {
        if case .olvidarRecibo(let p) = primero.accion { return p }
        return hallazgos.count == 1 ? primero.url.lastPathComponent : "\(hallazgos.count) archivos temporales"
    }
    var carpeta: String { (primero.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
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
    enum Orden: String, CaseIterable { case nombre = "Nombre", tamano = "Tamaño" }

    let entorno = Entorno.real()
    var apps: [AppInstalada] = []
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

    var visibles: [AppInstalada] {
        let l = filtro.isEmpty ? apps : apps.filter { $0.nombre.localizedStandardContains(filtro) || $0.identificador.localizedStandardContains(filtro) }
        return orden == .nombre ? l : l.sorted { (pesoApps[$0.id] ?? -1) > (pesoApps[$1.id] ?? -1) }
    }
    var elegidos: [Hallazgo] { hallazgos.filter { marcados.contains($0.id) } }
    var pesoElegido: Int64 { elegidos.reduce(0) { $0 + (pesos[$1.id] ?? 0) } }
    var dudososMarcados: Int { elegidos.filter { $0.nivel == .posible }.count }

    func peso(_ f: Fila) -> Int64? {
        let p = f.hallazgos.compactMap { pesos[$0.id] }
        return p.count == f.hallazgos.count ? p.reduce(0, +) : nil
    }

    func cargar() {
        accesoTotal = entorno.tieneAccesoTotal
        let e = entorno, propia = Bundle.main.bundleIdentifier
        tareaPesos?.cancel()
        tareaPesos = Task {
            let l = await Task.detached { AppInstalada.instaladas(e).filter { !$0.esDeApple && $0.identificador != propia } }.value
            guard !Task.isCancelled else { return }
            sueltas.removeAll { l.contains($0) || !FileManager.default.fileExists(atPath: $0.url.path) }
            apps = l + sueltas
            if let x = elegida, !apps.contains(x) { elegida = nil }
            for a in apps where pesoApps[a.id] == nil {
                if Task.isCancelled { return }
                pesoApps[a.id] = await Task.detached(priority: .utility) { Disco.Medidor().medir(a.url) }.value
            }
        }
    }

    func buscar() {
        tareaBusqueda?.cancel()
        hallazgos = []; filas = []; pesos = [:]; marcados = []; midiendo = false
        guard let app = elegida else { buscando = false; return }
        buscando = true
        let e = entorno, conPermiso = accesoTotal
        tareaBusqueda = Task {
            // Se relee todo lo instalado: comparar con las demas apps es lo que evita borrar algo ajeno.
            let r = await Task.detached(priority: .userInitiated) {
                Buscador(entorno: e, instaladas: AppInstalada.instaladas(e)).buscar(app)
            }.value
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
        if !apps.contains(a) { sueltas.append(a); apps.append(a) }
        elegida = a
        return true
    }

    func eliminar(forzar: Bool = false) {
        guard let app = elegida, trabajando == nil else { return }
        let lista = elegidos, e = entorno
        trabajando = "Cerrando \(app.nombre)"
        Task {
            guard await Task.detached(operation: { Eliminador.cerrar(app, forzar: forzar) }).value else {
                trabajando = nil
                preguntarForzar = true
                return
            }
            let r = await Task.detached { [self] in
                Eliminador(entorno: e).eliminar(app, lista) { t in Task { @MainActor in if self.trabajando != nil { self.trabajando = t } } }
            }.value
            trabajando = nil
            informe = Informe(app: app, resultado: r, espacio: r.movidos.reduce(Int64(0)) { $0 + (pesos[$1.origen.path] ?? 0) })
            pesoApps[app.id] = nil
            cargar()
            if r.interrumpido != nil { buscar() }
        }
    }

    func liberar() {
        guard let i = informe, trabajando == nil else { return }
        trabajando = "Borrando para siempre"
        let e = entorno
        Task {
            let f = await Task.detached { Eliminador(entorno: e).vaciar(i.resultado.movidos) }.value
            trabajando = nil
            informe?.liberado = f.isEmpty
            informe?.resultado.fallos += f
        }
    }
}

extension Int64 {
    var legible: String { self == 0 ? "0 kB" : formatted(.byteCount(style: .file)) }
}
