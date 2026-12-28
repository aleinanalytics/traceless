import Foundation
import AppKit

public struct Movido: Sendable {
    public let origen: URL
    public let enPapelera: URL
}

public struct Fallo: Identifiable, Sendable {
    public let url: URL
    public let motivo: String
    public var id: String { url.path }
}

public struct Resultado: Sendable {
    public var movidos: [Movido] = []
    public var fallos: [Fallo] = []
    /// Se corto antes de tocar los datos porque la app no se pudo quitar.
    public var interrumpido: String?
    public init() {}
}

/// Lo que toca el sistema de verdad. En las pruebas se reemplaza.
public struct Operaciones {
    public enum Admin { case listo, cancelado, error(String) }
    public var aPapelera: (URL) throws -> URL
    public var comoAdmin: (_ tareas: [String], _ recibos: [String], _ mover: [URL], _ paso: URL) -> Admin
    public var carpetaPapelera: URL
    /// Donde root aparta las cosas. Es una carpeta del sistema en la que nadie puede tocar lo de otro.
    public var carpetaDePaso: URL
    public var limpiarSistema: (_ app: AppInstalada, _ tareas: [String]) -> Void

    public init(aPapelera: @escaping (URL) throws -> URL,
                comoAdmin: @escaping ([String], [String], [URL], URL) -> Admin,
                carpetaPapelera: URL,
                carpetaDePaso: URL = URL(fileURLWithPath: "/private/var/tmp"),
                limpiarSistema: @escaping (AppInstalada, [String]) -> Void) {
        self.aPapelera = aPapelera
        self.comoAdmin = comoAdmin
        self.carpetaPapelera = carpetaPapelera
        self.carpetaDePaso = carpetaDePaso
        self.limpiarSistema = limpiarSistema
    }

    public static func reales(_ e: Entorno) -> Operaciones {
        Operaciones(
            aPapelera: { u in
                var r: NSURL?
                try FileManager.default.trashItem(at: u, resultingItemURL: &r)
                guard let r = r as URL? else { throw ErrorDeGuardia(description: String(localized: "La Papelera no informó dónde quedó")) }
                return r
            },
            comoAdmin: Administrador.ejecutar,
            carpetaPapelera: e.home.appendingPathComponent(".Trash"),
            limpiarSistema: { app, tareas in
                for t in tareas { Proceso.correr("/bin/launchctl", ["bootout", "gui/\(getuid())/\(t)"]) }
                guard !app.identificador.isEmpty else { return }
                // Permisos de camara, microfono, archivos, etc. que se le dieron a la app.
                Proceso.correr("/usr/bin/tccutil", ["reset", "All", app.identificador])
            })
    }
}

enum Administrador {
    /// Texto fijo: las rutas entran siempre como argumentos, nunca pegadas adentro del comando.
    ///
    /// Como root solo se aparta cada cosa a una carpeta nueva y cerrada, y ahi se cambia el dueño. A la Papelera la manda
    /// despues la app, sin privilegios. Asi, un programa que cambie carpetas por enlaces a mitad de camino no logra que root
    /// mueva otra cosa (el "cd" queda atado a la carpeta ya verificada) ni regale un archivo ajeno (se saltean los enlaces duros).
    static let guion = """
    dueno="$1"; paso="$2"; shift 2
    /bin/mkdir -m 700 "$paso" || exit 0
    while [ $# -ge 3 ]; do
      op="$1"; a="$2"; b="$3"; shift 3
      case "$op" in
        tarea) /bin/launchctl bootout "system/$a" 2>/dev/null ;;
        recibo) /usr/sbin/pkgutil --forget "$a" >/dev/null 2>&1 ;;
        app|mover)
          padre="${a%/*}"; nombre="${a##*/}"
          /bin/mkdir -m 700 "$paso/$b" && (
            cd -P "$padre" && [ "$(/bin/pwd -P)" = "$padre" ] && /bin/mv -n "./$nombre" "$paso/$b/$nombre"
          ) 2>/dev/null && /usr/bin/find -P "$paso/$b" -xdev '(' -type d -o -links 1 ')' -exec /usr/sbin/chown -h "$dueno" '{}' + 2>/dev/null
          # La app va primero: si no se pudo mover, no se sigue con lo demas.
          if [ "$op" = app ] && [ -e "$a" ]; then break; fi ;;
      esac
    done
    /usr/sbin/chown -h "$dueno" "$paso"
    exit 0
    """
    /// Tambien fijo: el texto del cartel, que cambia con el idioma, entra como primer argumento.
    static let applescript = """
    on run argv
      set orden to "/bin/sh -c"
      repeat with x in rest of argv
        set orden to orden & " " & quoted form of (x as text)
      end repeat
      do shell script orden with prompt (item 1 of argv) with administrator privileges
    end run
    """
    static var aviso: String { String(localized: "Traceless necesita permiso para quitar archivos instalados para todo el sistema.") }

    static func argumentos(_ tareas: [String], _ recibos: [String], _ mover: [URL], _ paso: URL) -> [String] {
        [guion, "traceless", "\(getuid())", paso.path]
            + mover.enumerated().flatMap { [$0 == 0 && $1.pathExtension == "app" ? "app" : "mover", $1.path, "\($0)"] }
            + tareas.flatMap { ["tarea", $0, "-"] } + recibos.flatMap { ["recibo", $0, "-"] }
    }

    static func ejecutar(_ tareas: [String], _ recibos: [String], _ mover: [URL], _ paso: URL) -> Operaciones.Admin {
        let r = Proceso.correr("/usr/bin/osascript", ["-e", applescript, aviso] + argumentos(tareas, recibos, mover, paso))
        if r.codigo == 0 { return .listo }
        return r.error.contains("-128") ? .cancelado : .error(r.error.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

public struct Eliminador {
    let entorno: Entorno
    let ops: Operaciones

    public init(entorno: Entorno, operaciones: Operaciones? = nil) {
        self.entorno = entorno
        ops = operaciones ?? .reales(entorno)
    }

    /// Lo que es de root, o esta en una carpeta donde el usuario no escribe, pide contraseña.
    public static func pideAdmin(_ u: URL) -> Bool {
        var s = stat()
        guard lstat(u.path, &s) == 0 else { return false }
        if access(u.deletingLastPathComponent().path, W_OK) != 0 { return true }
        return s.st_uid != getuid() && (s.st_mode & S_IFMT) == S_IFDIR
    }

    /// Todo va a la Papelera. La app primero: si no se puede mover, sus datos no se tocan.
    public func eliminar(_ app: AppInstalada, _ elegidos: [Hallazgo], avance: (String) -> Void = { _ in }) -> Resultado {
        var res = Resultado()
        let guardia = Guardia(entorno: entorno, app: app)
        var normales: [(origen: URL, real: URL)] = [], admin: [(origen: URL, real: URL)] = [], recibos: [String] = []
        var tareasUsuario: [String] = [], tareasSistema: [String] = []

        for h in elegidos {
            if case .olvidarRecibo(let id) = h.accion { recibos.append(id); continue }
            do {
                let real = try guardia.validar(h.url)
                let carpeta = h.url.deletingLastPathComponent().lastPathComponent
                if h.url.pathExtension == "plist", ["LaunchAgents", "LaunchDaemons"].contains(carpeta),
                   let etiqueta = Disco.plist(h.url)?["Label"] as? String, !etiqueta.lowercased().hasPrefix("com.apple.") {
                    if carpeta == "LaunchDaemons" { tareasSistema.append(etiqueta) } else { tareasUsuario.append(etiqueta) }
                }
                if Self.pideAdmin(real) { admin.append((h.url, real)) } else { normales.append((h.url, real)) }
            } catch { res.fallos.append(Fallo(url: h.url, motivo: "\(error)")) }
        }
        func orden(_ a: URL, _ b: URL) -> Bool {
            if (a.path == app.url.path) != (b.path == app.url.path) { return a.path == app.url.path }
            return a.path.count > b.path.count
        }
        normales.sort { orden($0.origen, $1.origen) }
        admin.sort { orden($0.origen, $1.origen) }

        // La contraseña solo es obligatoria si la propia app la necesita. Si no, se pide al final y cancelarla
        // deja sin borrar esos pocos archivos, no toda la desinstalacion.
        let appPideAdmin = admin.first?.origen.path == app.url.path
        if appPideAdmin {
            avance(String(localized: "Esperando la contraseña de administrador"))
            let r = conAdmin(tareasSistema, recibos, admin, &res)
            if Disco.existe(app.url) {
                res.fallos = []
                switch r {
                case .cancelado: res.interrumpido = String(localized: "Se canceló el pedido de contraseña. No se borró nada.")
                case .error(let m): res.interrumpido = String(localized: "Falló el paso con permisos de administrador: \(m)")
                case .listo: res.interrumpido = String(localized: "macOS no dejó quitar la app, así que sus datos quedaron como estaban.")
                }
                return res
            }
        }

        ops.limpiarSistema(app, tareasUsuario)
        var pendientes: [(origen: URL, real: URL)] = appPideAdmin ? [] : admin
        for n in normales {
            avance(n.origen.lastPathComponent)
            guard Disco.existe(n.real) else { continue }
            do { res.movidos.append(Movido(origen: n.origen, enPapelera: try ops.aPapelera(n.real))) } catch {
                if n.origen.path == app.url.path {
                    res.interrumpido = String(localized: "No se pudo quitar la app, así que sus datos quedaron como estaban. \(error.localizedDescription)")
                    return res
                }
                // Archivos sueltos de root en carpetas donde el usuario si escribe.
                if Self.esAjeno(n.real) { pendientes.append(n) }
                else { res.fallos.append(Fallo(url: n.origen, motivo: error.localizedDescription)) }
            }
        }

        let recibosPendientes = appPideAdmin ? [] : recibos
        if !pendientes.isEmpty || !recibosPendientes.isEmpty {
            avance(String(localized: "Esperando la contraseña de administrador"))
            _ = conAdmin(appPideAdmin ? [] : tareasSistema, recibosPendientes, pendientes, &res)
        }
        return res
    }

    /// Paso con contraseña. Mira el disco, no lo que dice el comando: solo cuenta como movido lo que de verdad se movio.
    private func conAdmin(_ tareas: [String], _ recibos: [String], _ l: [(origen: URL, real: URL)], _ res: inout Resultado) -> Operaciones.Admin {
        let fm = FileManager.default
        let paso = ops.carpetaDePaso.appendingPathComponent("traceless-\(UUID().uuidString)")
        let r = ops.comoAdmin(tareas, recibos, l.map(\.real), paso)
        var motivo = String(localized: "macOS no dejó moverlo")
        if case .cancelado = r { motivo = String(localized: "Necesitaba la contraseña de administrador") }
        if case .error(let m) = r { motivo = m }
        for (i, m) in l.enumerated() {
            let apartado = paso.appendingPathComponent("\(i)/\(m.real.lastPathComponent)")
            if Disco.existe(apartado) {
                do { res.movidos.append(Movido(origen: m.origen, enPapelera: try ops.aPapelera(apartado))) }
                catch { res.fallos.append(Fallo(url: m.origen, motivo: String(localized: "Se quitó, pero no llegó a la Papelera. Quedó en \(apartado.path)"))) }
            } else if Disco.existe(m.real) { res.fallos.append(Fallo(url: m.origen, motivo: motivo)) }
            rmdir(fm.fileSystemRepresentation(withPath: paso.path + "/\(i)")) // solo si quedo vacia
        }
        rmdir(fm.fileSystemRepresentation(withPath: paso.path))
        return r
    }

    private static func esAjeno(_ u: URL) -> Bool {
        var s = stat()
        return lstat(u.path, &s) == 0 && s.st_uid != getuid()
    }

    /// Borra para siempre solo lo que esta desinstalacion mando a la Papelera. El resto de la Papelera no se toca.
    public func vaciar(_ movidos: [Movido]) -> [Fallo] {
        guard let papelera = Disco.real(ops.carpetaPapelera) else {
            return movidos.map { Fallo(url: $0.enPapelera, motivo: String(localized: "No se puede leer la Papelera")) }
        }
        return movidos.compactMap { m in
            guard Disco.real(m.enPapelera.deletingLastPathComponent()) == papelera else {
                return Fallo(url: m.enPapelera, motivo: String(localized: "No está en la Papelera"))
            }
            guard Disco.existe(m.enPapelera) else { return nil }
            do { try FileManager.default.removeItem(at: m.enPapelera); return nil }
            catch { return Fallo(url: m.enPapelera, motivo: error.localizedDescription) }
        }
    }

    // MARK: Cerrar la app

    /// Procesos cuyo ejecutable esta dentro de la app, incluidos los ayudantes sin ventana.
    public static func procesos(de app: AppInstalada) -> [pid_t] {
        guard let base = Disco.real(app.url) else { return [] }
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let k = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(k, 0))).filter { p in
            guard p > 0, p != getpid() else { return false }
            var b = [CChar](repeating: 0, count: 4096)
            return proc_pidpath(p, &b, UInt32(b.count)) > 0 && Disco.dentro(String(cString: b), base)
        }
    }

    /// Pide el cierre normal, para que la app pueda avisar si hay algo sin guardar. true si quedo cerrada.
    public static func cerrar(_ app: AppInstalada, forzar: Bool, espera: TimeInterval = 8) -> Bool {
        let ps = procesos(de: app)
        if ps.isEmpty { return true }
        for p in ps {
            if forzar { kill(p, SIGKILL) } else if let r = NSRunningApplication(processIdentifier: p) { r.terminate() }
        }
        let fin = Date().addingTimeInterval(espera)
        while Date() < fin {
            Thread.sleep(forTimeInterval: 0.25)
            let quedan = procesos(de: app)
            if quedan.isEmpty { return true }
            // Cerrada la ventana, a los ayudantes que quedan se les pide terminar.
            if !forzar, !quedan.contains(where: { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular }) {
                quedan.forEach { kill($0, SIGTERM) }
            }
        }
        return procesos(de: app).isEmpty
    }
}
