import SwiftUI
import Motor

@main
struct TracelessApp: App {
    @State private var modelo = Modelo()
    var body: some Scene {
        Window("Traceless", id: "principal") {
            Principal().environment(modelo).frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Actualizar lista") { modelo.recargar() }.keyboardShortcut("r")
            }
        }
    }
}

struct Icono: View {
    let url: URL
    let lado: CGFloat
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: lado, height: lado).accessibilityHidden(true)
    }
}

/// El icono de una app que ya no esta se fue con ella.
struct IconoDeApp: View {
    let app: AppInstalada
    let lado: CGFloat
    var body: some View {
        if app.desinstalada {
            Image(systemName: "app.dashed").resizable().scaledToFit().fontWeight(.light).foregroundStyle(.secondary)
                .padding(lado * 0.08).frame(width: lado, height: lado).accessibilityHidden(true)
        } else { Icono(url: app.url, lado: lado) }
    }
}

struct Principal: View {
    @Environment(Modelo.self) private var m
    @Environment(\.scenePhase) private var fase

    var body: some View {
        @Bindable var m = m
        NavigationSplitView {
            List(m.visibles, selection: Binding(get: { m.elegida?.id }, set: { id in m.elegida = m.visibles.first { $0.id == id } })) { a in
                HStack(spacing: 10) {
                    IconoDeApp(app: a, lado: 26)
                    Text(a.nombre).lineLimit(1)
                    Spacer(minLength: 4)
                    if let p = m.pesoApps[a.id] { Text(p.legible).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
                }
                .padding(.vertical, 2)
                .tag(a.id)
            }
            .searchable(text: $m.filtro, placement: .sidebar, prompt: "Buscar app")
            .overlay {
                if m.vista == .restos && !m.restosListos { ProgressView("Buscando restos").controlSize(.small) }
                else if m.vista == .restos && m.restos.isEmpty {
                    ContentUnavailableView("No hay restos", systemImage: "checkmark.circle", description: Text("Ninguna app desinstalada dejó archivos que se puedan reconocer."))
                } else if !m.apps.isEmpty && m.visibles.isEmpty { ContentUnavailableView.search(text: m.filtro) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Mostrar", selection: $m.vista) {
                    Text("Instaladas").tag(Modelo.Vista.instaladas)
                    Text("Restos").tag(Modelo.Vista.restos)
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            .toolbar {
                Menu {
                    Picker("Ordenar por", selection: $m.orden) { ForEach(Modelo.Orden.allCases, id: \.self) { Text($0.titulo) } }.pickerStyle(.inline)
                } label: { Label("Ordenar", systemImage: "arrow.up.arrow.down") }
            }
            .disabled(m.trabajando != nil)
        } detail: {
            VStack(spacing: 0) {
                if !m.accesoTotal { AvisoPermiso() }
                if let a = m.elegida { Detalle(app: a) } else if m.vista == .restos {
                    ContentUnavailableView("Restos de apps desinstaladas", systemImage: "app.dashed",
                                           description: Text("Estas apps ya no están en la Mac, pero dejaron archivos. Si guardás apps en un disco externo, conectalo antes de borrar: sin él parecen desinstaladas."))
                } else {
                    ContentUnavailableView("Elegí una app", systemImage: "app.dashed",
                                           description: Text("Vas a ver todo lo que dejó en la Mac antes de borrar nada. También podés arrastrar una app hasta acá."))
                }
            }
        }
        .dropDestination(for: URL.self) { u, _ in m.trabajando == nil && (u.first.map(m.soltar) ?? false) }
        .onOpenURL { u in if m.trabajando == nil { _ = m.soltar(u) } } // app soltada sobre el icono del Dock
        .task { m.cargar() }
        #if DEBUG
        .task { await fotografiar(m) }
        #endif
        .onChange(of: fase) { _, f in
            // Al volver de Ajustes del Sistema se nota si ya dio el permiso.
            if f == .active, !m.accesoTotal, m.hayAcceso { m.recargar() }
        }
        .sheet(item: $m.informe) { _ in VistaInforme() }
        .alert("\(m.elegida?.nombre ?? "") sigue abierta", isPresented: $m.preguntarForzar) {
            Button("Cancelar", role: .cancel) {}
            Button("Forzar el cierre y eliminar", role: .destructive) { m.eliminar(forzar: true) }
        } message: { Text("Puede estar esperando que guardes algo. Si forzás el cierre, lo que no guardaste se pierde.") }
    }
}

struct AvisoPermiso: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Falta el acceso total al disco").fontWeight(.semibold)
                Text("Sin ese permiso, macOS no deja medir ni borrar algunas carpetas. Activá Traceless en la lista y volvé a abrirla.")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer()
            Button("Abrir Ajustes") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 10))
        .padding([.horizontal, .top], 16)
    }
}

struct Detalle: View {
    @Environment(Modelo.self) private var m
    let app: AppInstalada
    @State private var confirmar = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                IconoDeApp(app: app, lado: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.nombre).font(.title2.weight(.semibold))
                    Text([app.desinstalada ? String(localized: "Ya no está instalada") : app.version.isEmpty ? nil : String(localized: "Versión \(app.version)"), app.identificador.isEmpty ? String(localized: "Sin identificador") : app.identificador].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                if m.buscando || m.midiendo { ProgressView().controlSize(.small) }
            }
            .padding(16)
            Divider()
            if m.buscando {
                Spacer(); Text("Buscando sus archivos").foregroundStyle(.secondary); Spacer()
            } else { lista }
            Divider()
            pie
        }
        .confirmationDialog(app.desinstalada ? "¿Eliminar los restos de \(app.nombre)?" : "¿Eliminar \(app.nombre) y sus archivos?", isPresented: $confirmar) {
            Button("Mover todo a la Papelera", role: .destructive) { m.eliminar() }
            Button("Cancelar", role: .cancel) {}
        } message: { Text(advertencia) }
    }

    private var advertencia: String {
        var t = app.desinstalada
            ? String(localized: "Se van \(m.elegidos.count) elementos (\(m.pesoElegido.legible)). Puede haber datos que solo estaban en esa app, como cuentas, chats o marcadores. Quedan en la Papelera hasta que la vacíes.")
            : String(localized: "Se van \(m.elegidos.count) elementos (\(m.pesoElegido.legible)), incluidos los datos que guardaste dentro de la app: sesiones, partidas, configuraciones. Quedan en la Papelera hasta que la vacíes.")
        if m.dudososMarcados > 0 { t += "\n\n" + String(localized: "Marcaste \(m.dudososMarcados) que podrían ser de otra app.") }
        return t
    }

    private var lista: some View {
        let seguras = m.filas.filter { $0.primero.nivel == .seguro }, dudosas = m.filas.filter { $0.primero.nivel == .posible }
        return List {
            ForEach(Categoria.allCases, id: \.self) { c in
                let f = seguras.filter { $0.primero.categoria == c }
                if !f.isEmpty { Section(c.titulo) { ForEach(f) { VistaFila(fila: $0) } } }
            }
            if !dudosas.isEmpty {
                Section {
                    ForEach(dudosas) { VistaFila(fila: $0) }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Para revisar")
                        Text("Podrían ser de otra app, por eso no vienen marcados.").font(.callout).fontWeight(.regular)
                    }
                }
            }
        }
        .listStyle(.inset)
        .disabled(m.trabajando != nil)
    }

    private var listo: Bool { app.desinstalada ? !m.marcados.isEmpty : m.marcados.contains(app.url.path) }

    private var pie: some View {
        HStack(spacing: 12) {
            if let t = m.trabajando {
                ProgressView().controlSize(.small)
                Text(t).lineLimit(1).truncationMode(.middle)
            } else {
                Text(m.pesoElegido.legible).font(.title3.weight(.semibold)).monospacedDigit()
                Text("\(m.elegidos.count) elementos marcados").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Eliminar…", role: .destructive) { confirmar = true }
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
                .disabled(m.trabajando != nil || m.buscando || !listo)
                .help(listo || app.desinstalada ? Text(verbatim: "") : Text("Marcá la aplicación para poder eliminarla"))
        }
        .padding(16)
    }
}

struct VistaFila: View {
    @Environment(Modelo.self) private var m
    let fila: Fila

    var body: some View {
        HStack(spacing: 10) {
            Toggle(fila.titulo, isOn: Binding(get: { fila.hallazgos.allSatisfy { m.marcados.contains($0.id) } }, set: { m.alternar(fila, $0) }))
                .toggleStyle(.checkbox).labelsHidden()
            Icono(url: fila.primero.url, lado: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(fila.titulo).lineLimit(1).truncationMode(.middle)
                Text(fila.primero.nivel == .posible ? "\(fila.primero.motivo) · \(fila.carpeta)" : fila.carpeta)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let p = m.peso(fila) { Text(p.legible).monospacedDigit().foregroundStyle(.secondary) }
            else if !m.midiendo { Text("Sin permiso").foregroundStyle(.tertiary) }
        }
        .padding(.vertical, 2)
        .help(Text(verbatim: "\(fila.primero.motivo)\n\(fila.primero.url.path)"))
        .contextMenu {
            Button("Mostrar en el Finder") { NSWorkspace.shared.activateFileViewerSelecting([fila.primero.url]) }
            Button("Copiar ruta") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fila.hallazgos.map(\.url.path).joined(separator: "\n"), forType: .string)
            }
        }
    }
}

struct VistaInforme: View {
    @Environment(Modelo.self) private var m
    @State private var confirmar = false

    var body: some View {
        if let i = m.informe {
            VStack(alignment: .leading, spacing: 14) {
                Text(titulo(i)).font(.title2.weight(.semibold))
                Text(texto(i)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !i.resultado.fallos.isEmpty {
                    Text("Quedaron \(i.resultado.fallos.count) sin borrar").fontWeight(.semibold)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(i.resultado.fallos.enumerated()), id: \.offset) { _, f in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((f.url.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                                    Text(f.motivo).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 160)
                    if !m.accesoTotal { Text("Con el acceso total al disco activado, la mayoría se puede borrar.").font(.callout) }
                }
                HStack {
                    if let t = m.trabajando { ProgressView().controlSize(.small); Text(t).foregroundStyle(.secondary) }
                    Spacer()
                    if !i.resultado.movidos.isEmpty && !i.liberado {
                        Button("Borrar para siempre…", role: .destructive) { confirmar = true }
                    }
                    Button("Listo") { m.informe = nil }.keyboardShortcut(.defaultAction)
                }
                .disabled(m.trabajando != nil)
            }
            .padding(24).frame(width: 480)
            .confirmationDialog("¿Borrar para siempre estos \(i.resultado.movidos.count) elementos?", isPresented: $confirmar) {
                Button("Borrar para siempre", role: .destructive) { m.liberar() }
                Button("Cancelar", role: .cancel) {}
            } message: { Text("No se puede deshacer. El resto de tu Papelera no se toca.") }
        }
    }

    private func titulo(_ i: Informe) -> String {
        if i.resultado.interrumpido != nil { return String(localized: "No se eliminó \(i.app.nombre)") }
        return i.liberado ? String(localized: "Espacio liberado") : i.app.desinstalada
            ? String(localized: "Los restos de \(i.app.nombre) están en la Papelera") : String(localized: "\(i.app.nombre) está en la Papelera")
    }

    private func texto(_ i: Informe) -> String {
        if let t = i.resultado.interrumpido { return t }
        if i.liberado { return String(localized: "Se borraron para siempre \(i.resultado.movidos.count) elementos: \(i.espacio.legible).") }
        return String(localized: "Se movieron \(i.resultado.movidos.count) elementos (\(i.espacio.legible)). El espacio se recupera recién cuando los borres para siempre.")
    }
}

#if DEBUG
/// Solo para revisar la interfaz: TRACELESS_FOTO="/ruta.png" TRACELESS_ESPERA=8 guarda la ventana y cierra.
@MainActor private func fotografiar(_ m: Modelo) async {
    let v = ProcessInfo.processInfo.environment
    guard let ruta = v["TRACELESS_FOTO"] else { return }
    if let r = v["TRACELESS_RESTOS"] {
        m.vista = .restos
        while !m.restosListos { try? await Task.sleep(for: .milliseconds(100)) }
        m.elegida = m.restos.first { $0.nombre == r }
    }
    try? await Task.sleep(for: .seconds(Double(v["TRACELESS_ESPERA"] ?? "") ?? 6))
    // En la Mac de mentira se puede probar el borrado entero.
    if Modelo.demo != nil, v["TRACELESS_ELIMINAR"] != nil {
        m.eliminar()
        while m.informe == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
    }
    // Solo se elimina solo la app falsa de las pruebas.
    if v["TRACELESS_ELIMINAR"] != nil, m.elegida?.identificador.hasPrefix("com.pruebarastro") == true {
        m.eliminar()
        try? await Task.sleep(for: .seconds(4))
        if v["TRACELESS_ELIMINAR"] == "siempre" { m.liberar(); try? await Task.sleep(for: .seconds(2)) }
    }
    // Una app puede capturar su propia ventana sin permiso de grabacion; el SDK nuevo oculta la funcion, por eso dlsym.
    typealias Captura = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
       let p = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 700 }), case let w = p.attachedSheet ?? p,
       let i = unsafeBitCast(f, to: Captura.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() {
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ruta))
    }
    NSApp.terminate(nil)
}
#endif
