import Foundation

public enum Disco {
    static func existe(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }

    static func esCarpeta(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 && (s.st_mode & S_IFMT) == S_IFDIR }

    static func destinoDeEnlace(_ u: URL) -> URL? {
        guard let d = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) else { return nil }
        return URL(fileURLWithPath: d, relativeTo: u.deletingLastPathComponent()).standardizedFileURL
    }

    static func contenido(_ u: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).sorted().map { u.appendingPathComponent($0) }
    }

    static func plist(_ u: URL) -> [String: Any]? {
        guard let d = try? Data(contentsOf: u) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
    }

    /// Ruta real, resolviendo enlaces simbolicos. nil si no existe.
    static func real(_ u: URL) -> String? {
        guard let p = realpath(u.path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    static func dentro(_ hijo: String, _ padre: String) -> Bool {
        hijo.hasPrefix(padre.hasSuffix("/") ? padre : padre + "/")
    }

    /// Los archivos clonados de APFS (y los enlaces duros) comparten espacio: cada grupo se cuenta una sola vez.
    public final class Medidor {
        private var clones = Set<UInt64>(), inodos = Set<UInt64>()
        public init() {}

        /// Espacio ocupado en disco. No sigue enlaces simbolicos.
        public func medir(_ u: URL, cancelado: () -> Bool = { false }) -> Int64 {
            var total: Int64 = 0
            guard let ruta = strdup(u.path) else { return 0 }
            defer { free(ruta) }
            var args: [UnsafeMutablePointer<CChar>?] = [ruta, nil]
            guard let f = fts_open(&args, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
            defer { fts_close(f) }
            while let e = fts_read(f) {
                if cancelado() { break }
                let tipo = Int32(e.pointee.fts_info)
                if tipo == FTS_DP || tipo == FTS_NS || tipo == FTS_ERR || tipo == FTS_DNR { continue }
                guard let s = e.pointee.fts_statp, s.pointee.st_blocks > 0 else { continue }
                if tipo == FTS_F {
                    if s.pointee.st_nlink > 1, !inodos.insert(s.pointee.st_ino).inserted { continue }
                    if let c = Self.clon(e.pointee.fts_accpath), !clones.insert(c).inserted { continue }
                }
                total += Int64(s.pointee.st_blocks) * 512
            }
            return total
        }

        private static func clon(_ ruta: UnsafePointer<CChar>) -> UInt64? {
            var a = attrlist()
            a.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            a.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID)
            var b = [UInt32](repeating: 0, count: 4)
            guard getattrlist(ruta, &a, &b, 16, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0, b[0] >= 12 else { return nil }
            let v = UInt64(b[1]) | UInt64(b[2]) << 32
            return v == 0 ? nil : v
        }
    }
}

public enum Proceso {
    @discardableResult
    static func correr(_ ruta: String, _ args: [String]) -> (codigo: Int32, salida: String, error: String) {
        let p = Process(), o = Pipe(), e = Pipe()
        p.executableURL = URL(fileURLWithPath: ruta)
        p.arguments = args
        p.standardOutput = o
        p.standardError = e
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "", error.localizedDescription) }
        // Se leen los dos a la vez: si uno se llena sin que nadie lo lea, el proceso queda trabado.
        var err = Data()
        let g = DispatchGroup()
        DispatchQueue.global().async(group: g) { err = e.fileHandleForReading.readDataToEndOfFile() }
        let out = o.fileHandleForReading.readDataToEndOfFile()
        g.wait()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
}
