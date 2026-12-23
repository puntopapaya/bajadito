// Bajadito, by Punto Papaya
// Interfaz nativa para yt-dlp. Se compila con las Command Line Tools (sin Xcode).
// Ojo: no se usa @State a propósito; en los SDK nuevos es un macro que pide Xcode completo.

import SwiftUI
import AppKit
import CryptoKit
import UniformTypeIdentifiers

let papaya = Color.papaya

// MARK: - Opciones

enum Formato: String, CaseIterable, Identifiable {
    case mp4, prores, mp3, wav
    var id: String { rawValue }
    var nombre: String {
        switch self {
        case .mp4: return "Video MP4"
        case .prores: return "ProRes 422 para editar"
        case .mp3: return "Audio MP3"
        case .wav: return "Audio WAV"
        }
    }
    var esVideo: Bool { self == .mp4 || self == .prores }
}

enum Calidad: String, CaseIterable, Identifiable {
    case maxima, p2160, p1440, p1080, p720, p480
    var id: String { rawValue }
    var nombre: String {
        switch self {
        case .maxima: return "La máxima"
        case .p2160: return "4K"
        case .p1440: return "1440p"
        case .p1080: return "1080p"
        case .p720: return "720p"
        case .p480: return "480p"
        }
    }
    var orden: String { self == .maxima ? "res" : "res:" + rawValue.dropFirst() }
    var sobreHD: Bool { self == .maxima || self == .p2160 || self == .p1440 }
}

enum Navegador: String, CaseIterable, Identifiable {
    case ninguno, safari, chrome, firefox, brave, edge
    var id: String { rawValue }
    var nombre: String { self == .ninguno ? "No usar" : rawValue.capitalized }
}

final class Ajustes: ObservableObject {
    static let shared = Ajustes()
    private let d = UserDefaults.standard
    @Published var formato: Formato { didSet { d.set(formato.rawValue, forKey: "formato") } }
    @Published var calidad: Calidad { didSet { d.set(calidad.rawValue, forKey: "calidad") } }
    @Published var subtitulos: Bool { didSet { d.set(subtitulos, forKey: "subtitulos") } }
    @Published var navegador: Navegador { didSet { d.set(navegador.rawValue, forKey: "navegador") } }
    @Published var carpeta: URL { didSet { d.set(carpeta.path, forKey: "carpeta") } }

    private init() {
        formato = Formato(rawValue: d.string(forKey: "formato") ?? "") ?? .mp4
        calidad = Calidad(rawValue: d.string(forKey: "calidad") ?? "") ?? .p1080
        subtitulos = d.bool(forKey: "subtitulos")
        navegador = Navegador(rawValue: d.string(forKey: "navegador") ?? "") ?? .ninguno
        if let p = d.string(forKey: "carpeta") {
            carpeta = URL(fileURLWithPath: p)
        } else {
            carpeta = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
    }

    func elegirCarpeta() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = carpeta
        p.prompt = "Usar esta carpeta"
        if p.runModal() == .OK, let u = p.url { carpeta = u }
    }
}

// MARK: - Procesos

/// Corre un programa y entrega su salida línea por línea.
final class Corredor {
    private let proceso = Process()
    private let candado = NSLock()
    private var detenido = false

    func detener() {
        candado.lock(); detenido = true; candado.unlock()
        guard proceso.isRunning else { return }
        proceso.interrupt()
        let p = proceso
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { p.terminate() } }
    }

    private func leer(_ h: FileHandle, _ linea: (String) -> Void) {
        var buf = Data()
        while true {
            let d = h.availableData
            if d.isEmpty { break }
            buf.append(d)
            while let i = buf.firstIndex(of: 10) {
                linea(String(decoding: buf[buf.startIndex..<i], as: UTF8.self))
                buf = Data(buf[buf.index(after: i)...])
            }
        }
        if !buf.isEmpty { linea(String(decoding: buf, as: UTF8.self)) }
    }

    /// Bloquea hasta terminar: llamar siempre fuera del hilo principal.
    func correr(_ exe: URL, _ args: [String], salida: @escaping (String) -> Void,
                errores: @escaping (String) -> Void) throws -> Int32 {
        proceso.executableURL = exe
        proceso.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Motor.bin.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        env["LANG"] = "en_US.UTF-8"
        proceso.environment = env
        let o = Pipe(), e = Pipe()
        proceso.standardOutput = o
        proceso.standardError = e
        proceso.standardInput = FileHandle.nullDevice
        candado.lock()
        if detenido { candado.unlock(); throw Falla("Cancelado") }
        do { try proceso.run() } catch { candado.unlock(); throw error }
        candado.unlock()
        let g = DispatchGroup()
        g.enter()
        Thread.detachNewThread { self.leer(e.fileHandleForReading, errores); g.leave() }
        leer(o.fileHandleForReading, salida)
        g.wait()
        proceso.waitUntilExit()
        return proceso.terminationStatus
    }
}

// MARK: - Motor (yt-dlp, FFmpeg y Deno)

final class Descargador: NSObject, URLSessionDownloadDelegate {
    private var cont: CheckedContinuation<URL, Error>?
    private let avance: (Double) -> Void
    init(_ avance: @escaping (Double) -> Void) { self.avance = avance }

    func bajar(_ url: URL) async throws -> URL {
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { c in
            cont = c
            s.downloadTask(with: url).resume()
        }
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
        if t > 0 { avance(Double(w) / Double(t)) }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        let codigo = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        guard codigo == 200 else {
            cont?.resume(throwing: Falla("El servidor respondió \(codigo).")); cont = nil; return
        }
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("bajadito-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: loc, to: dst)
            cont?.resume(returning: dst)
        } catch { cont?.resume(throwing: error) }
        cont = nil
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e = e { cont?.resume(throwing: e); cont = nil }
    }
}

final class Motor: ObservableObject {
    static let shared = Motor()

    enum Estado: Equatable { case falta, trabajando(String, Double), listo, error(String) }
    @Published var estado: Estado = .falta
    @Published var aviso = ""

    static let raiz = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Bajadito/motor")
    static let bin = raiz.appendingPathComponent("bin")
    static let ytdlp = raiz.appendingPathComponent("yt-dlp/yt-dlp_macos")
    static let ffmpeg = bin.appendingPathComponent("ffmpeg")
    static let ffprobe = bin.appendingPathComponent("ffprobe")
    static let deno = bin.appendingPathComponent("deno")

    #if arch(arm64)
    private let archDeno = "aarch64", archFF = "arm64"
    private let huellas = ["ffmpeg": "8923876afa8db5585022d7860ec7e589af192f441c56793971276d450ed3bbfa",
                           "ffprobe": "d986a8ec7b030899fe66a8a288ed809a3543338705a3ce178cfb85869c5d80be"]
    #else
    private let archDeno = "x86_64", archFF = "x64"
    private let huellas = ["ffmpeg": "929b375c1182d956c51f7ac25e0b2b0411fb01f6f407aa15c9758efeb4242106",
                           "ffprobe": "d4da574d6e2e197bd259b47d69cf262df9e312af24ad960444f6d806d3d4c186"]
    #endif

    private let fm = FileManager.default
    private let d = UserDefaults.standard
    var version: String { d.string(forKey: "v.yt-dlp") ?? "sin instalar" }
    var ocupado: Bool { if case .trabajando = estado { return true }; return false }
    private var completo: Bool {
        [Motor.ytdlp, Motor.ffmpeg, Motor.ffprobe, Motor.deno].allSatisfy { fm.isExecutableFile(atPath: $0.path) }
    }

    func partir() {
        if completo {
            estado = .listo
            let ultima = d.double(forKey: "ultimaRevision")
            if Date().timeIntervalSince1970 - ultima > 3 * 86400 { actualizar(silencioso: true) }
        } else { instalar() }
    }

    func instalar() {
        guard !ocupado else { return }
        estado = .trabajando("Preparando…", 0)
        Task.detached { [self] in
            do {
                if !fm.isExecutableFile(atPath: Motor.ytdlp.path) { try await ponerYtdlp(paso: "1 de 4") }
                if !fm.isExecutableFile(atPath: Motor.deno.path) { try await ponerDeno(paso: "2 de 4") }
                for (i, n) in ["ffmpeg", "ffprobe"].enumerated()
                where !fm.isExecutableFile(atPath: Motor.bin.appendingPathComponent(n).path) {
                    try await ponerFF(n, paso: "\(i + 3) de 4")
                }
                d.set(Date().timeIntervalSince1970, forKey: "ultimaRevision")
                enMain { self.estado = .listo; Cola.shared.bombear() }
            } catch {
                enMain { self.estado = .error(error.localizedDescription) }
            }
        }
    }

    /// Los sitios cambian seguido: yt-dlp hay que mantenerlo al día.
    func actualizar(silencioso: Bool) {
        guard !ocupado else { return }
        guard completo else { instalar(); return }
        if !silencioso { aviso = "Buscando…" }
        Task.detached { [self] in
            do {
                let y = try await ultimaVersion("yt-dlp/yt-dlp")
                let n = try await ultimaVersion("denoland/deno")
                d.set(Date().timeIntervalSince1970, forKey: "ultimaRevision")
                let faltaY = y != d.string(forKey: "v.yt-dlp"), faltaN = n != d.string(forKey: "v.deno")
                if !faltaY && !faltaN {
                    enMain { self.aviso = "Ya tienes la última versión." }; return
                }
                // Con descargas andando no se cambia nada por debajo.
                let libre = await MainActor.run { () -> Bool in
                    if Cola.shared.hayActivas { return false }
                    self.estado = .trabajando("Actualizando…", 0)
                    return true
                }
                guard libre else {
                    d.set(0, forKey: "ultimaRevision")
                    enMain { self.aviso = "Hay una versión nueva. Actualiza cuando terminen las descargas." }; return
                }
                if faltaY { try await ponerYtdlp(paso: "yt-dlp") }
                if faltaN { try await ponerDeno(paso: "Deno") }
                enMain { self.aviso = "Actualizado a \(self.version)."; self.estado = .listo; Cola.shared.bombear() }
            } catch {
                enMain {
                    self.aviso = silencioso ? "" : "No se pudo actualizar: \(error.localizedDescription)"
                    if self.ocupado { self.estado = self.completo ? .listo : .error(error.localizedDescription) }
                }
            }
        }
    }

    // GitHub redirige releases/latest/tag hacia la versión vigente.
    private func ultimaVersion(_ repo: String) async throws -> String {
        var r = URLRequest(url: URL(string: "https://github.com/\(repo)/releases/latest")!)
        r.httpMethod = "HEAD"
        r.cachePolicy = .reloadIgnoringLocalCacheData
        let (_, resp) = try await URLSession.shared.data(for: r)
        guard let u = resp.url, u.path.contains("/tag/") else { throw Falla("GitHub no respondió la versión.") }
        return u.lastPathComponent
    }

    private func bajar(_ url: String, _ que: String) async throws -> URL {
        try await Descargador { f in enMain { self.estado = .trabajando(que, f) } }.bajar(URL(string: url)!)
    }

    private func texto(_ url: String) async throws -> String {
        let (data, r) = try await URLSession.shared.data(from: URL(string: url)!)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Falla("No se pudo leer la huella de seguridad.") }
        return String(decoding: data, as: UTF8.self)
    }

    private func verificar(_ f: URL, _ esperado: String) throws {
        let h = try FileHandle(forReadingFrom: f)
        defer { try? h.close() }
        var sha = SHA256()
        while let d = try h.read(upToCount: 4 << 20), !d.isEmpty { sha.update(data: d) }
        let s = sha.finalize().map { String(format: "%02x", $0) }.joined()
        guard s == esperado.lowercased() else {
            throw Falla("El archivo descargado no coincide con su huella de seguridad, así que no se instaló.")
        }
    }

    private func correr(_ exe: String, _ args: [String]) throws {
        var err = ""
        let c = try Corredor().correr(URL(fileURLWithPath: exe), args, salida: { _ in }, errores: { err += $0 })
        guard c == 0 else { throw Falla("Falló la instalación. \(err)") }
    }

    private func carpetaTemporal() throws -> URL {
        let t = Motor.raiz.appendingPathComponent("tmp-" + UUID().uuidString)
        try fm.createDirectory(at: t, withIntermediateDirectories: true)
        return t
    }

    private func instalarArchivo(_ nuevo: URL, en dst: URL) throws {
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: nuevo) }
        else { try fm.moveItem(at: nuevo, to: dst) }
    }

    private func ponerYtdlp(paso: String) async throws {
        let v = try await ultimaVersion("yt-dlp/yt-dlp")
        let base = "https://github.com/yt-dlp/yt-dlp/releases/download/\(v)/"
        let sumas = try await texto(base + "SHA2-256SUMS")
        guard let l = sumas.split(separator: "\n").first(where: { $0.hasSuffix(" yt-dlp_macos.zip") }),
              let h = l.split(separator: " ").first else { throw Falla("No encontré la huella de yt-dlp.") }
        let z = try await bajar(base + "yt-dlp_macos.zip", "Bajando yt-dlp (\(paso))")
        defer { try? fm.removeItem(at: z) }
        try verificar(z, String(h))
        let t = try carpetaTemporal()
        defer { try? fm.removeItem(at: t) }
        let nuevo = t.appendingPathComponent("yt-dlp")
        try correr("/usr/bin/ditto", ["-xk", z.path, nuevo.path])
        try fm.setAttributes([.posixPermissions: 0o755],
                             ofItemAtPath: nuevo.appendingPathComponent("yt-dlp_macos").path)
        try instalarArchivo(nuevo, en: Motor.raiz.appendingPathComponent("yt-dlp"))
        d.set(v, forKey: "v.yt-dlp")
    }

    private func ponerDeno(paso: String) async throws {
        let v = try await ultimaVersion("denoland/deno")
        let u = "https://github.com/denoland/deno/releases/download/\(v)/deno-\(archDeno)-apple-darwin.zip"
        guard let h = try await texto(u + ".sha256sum").split(separator: " ").first else {
            throw Falla("No encontré la huella de Deno.")
        }
        let z = try await bajar(u, "Bajando Deno (\(paso))")
        defer { try? fm.removeItem(at: z) }
        try verificar(z, String(h))
        let t = try carpetaTemporal()
        defer { try? fm.removeItem(at: t) }
        try correr("/usr/bin/ditto", ["-xk", z.path, t.path])
        let f = t.appendingPathComponent("deno")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        try instalarArchivo(f, en: Motor.deno)
        d.set(v, forKey: "v.deno")
    }

    private func ponerFF(_ n: String, paso: String) async throws {
        let u = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/\(n)-darwin-\(archFF).gz"
        let bajado = try await bajar(u, "Bajando \(n) (\(paso))")
        defer { try? fm.removeItem(at: bajado) }
        try verificar(bajado, huellas[n]!)
        let t = try carpetaTemporal()
        defer { try? fm.removeItem(at: t) }
        let gz = t.appendingPathComponent(n + ".gz")
        try fm.moveItem(at: bajado, to: gz)
        try correr("/usr/bin/gunzip", [gz.path])
        let f = t.appendingPathComponent(n)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        try instalarArchivo(f, en: Motor.bin.appendingPathComponent(n))
    }
}

// MARK: - Cola

final class Item: ObservableObject, Identifiable {
    enum Estado { case analizando, enCola, bajando, convirtiendo, listo, error, cancelado }
    let id = UUID()
    let url: String
    let formato: Formato, calidad: Calidad, subtitulos: Bool, carpeta: URL
    var publicacionCompleta = false
    var corredor: Corredor?
    @Published var titulo: String
    @Published var sitio = ""
    @Published var miniatura: URL?
    @Published var estado: Estado
    @Published var progreso = 0.0
    @Published var detalle = ""
    @Published var archivo: URL?

    init(url: String, estado: Estado, base: Item? = nil) {
        let a = Ajustes.shared
        self.url = url
        self.titulo = url
        self.estado = estado
        formato = base?.formato ?? a.formato
        calidad = base?.calidad ?? a.calidad
        subtitulos = base?.subtitulos ?? a.subtitulos
        carpeta = base?.carpeta ?? a.carpeta
    }
    var activo: Bool { estado == .bajando || estado == .convirtiendo }
    var terminado: Bool { estado == .listo || estado == .error || estado == .cancelado }
    var trabajo: URL { carpeta.appendingPathComponent(".bajadito-" + id.uuidString) }
}

final class Cola: ObservableObject {
    static let shared = Cola()
    @Published var items: [Item] = []
    private let simultaneas = 3
    private var actividad: NSObjectProtocol?
    private let analisis: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 3; return q
    }()

    var hayActivas: Bool { items.contains { $0.activo || $0.estado == .analizando } }

    static func enlaces(_ t: String) -> [String] {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var vistos = Set<String>()
        return det.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
            guard let u = m.url, let e = u.scheme?.lowercased(), e == "http" || e == "https" else { return nil }
            return vistos.insert(u.absoluteString).inserted ? u.absoluteString : nil
        }
    }

    func agregar(_ enlaces: [String]) {
        for u in enlaces {
            let i = Item(url: u, estado: .analizando)
            items.insert(i, at: 0)
            analizar(i)
        }
    }

    private func comunes() -> [String] {
        var a = ["--ignore-config", "--encoding", "utf-8", "--color", "never",
                 "--ffmpeg-location", Motor.bin.path, "--js-runtimes", "deno:" + Motor.deno.path]
        let n = Ajustes.shared.navegador
        if n != .ninguno { a += ["--cookies-from-browser", n.rawValue] }
        return a
    }

    private func analizar(_ i: Item) {
        let args = comunes() + ["-J", "--flat-playlist", "--no-playlist", "--no-warnings", "--", i.url]
        analisis.addOperation {
            // Si el motor todavía se está instalando, espera.
            while true {
                var listo = false, fallo = false, cancelado = false
                DispatchQueue.main.sync {
                    if case .listo = Motor.shared.estado { listo = true }
                    if case .error = Motor.shared.estado { fallo = true }
                    cancelado = i.estado != .analizando
                }
                if cancelado { return }
                if fallo { enMain { self.fallar(i, "Falta instalar los componentes.") }; return }
                if listo { break }
                Thread.sleep(forTimeInterval: 0.4)
            }
            let c = Corredor()
            DispatchQueue.main.sync { i.corredor = c }
            var json = "", err = ""
            let candado = NSLock()
            let rc = (try? c.correr(Motor.ytdlp, args, salida: { json += $0 },
                                    errores: { l in candado.lock(); err += l + "\n"; candado.unlock() })) ?? -1
            let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
            enMain {
                guard i.estado == .analizando else { return }
                guard rc == 0, let o = o else { self.fallar(i, Cola.explicar(err)); return }
                self.recibir(i, o)
            }
        }
    }

    private func recibir(_ i: Item, _ o: [String: Any]) {
        llenar(i, o)
        if o["_type"] as? String == "playlist" {
            let entradas = (o["entries"] as? [[String: Any]]) ?? []
            if entradas.isEmpty { fallar(i, "No encontré videos en este enlace."); return }
            let sueltas = entradas.filter {
                (($0["_type"] as? String) ?? "").hasPrefix("url") && Cola.valido($0["url"] as? String)
            }
            if sueltas.count == entradas.count {
                if sueltas.count > 1 {
                    let a = NSAlert()
                    a.messageText = "Esta lista tiene \(sueltas.count) videos"
                    a.informativeText = i.titulo
                    a.addButton(withTitle: "Bajar los \(sueltas.count)")
                    a.addButton(withTitle: "Solo el primero")
                    a.addButton(withTitle: "Cancelar")
                    let r = a.runModal()
                    if r == .alertThirdButtonReturn { quitar(i); return }
                    reemplazar(i, r == .alertSecondButtonReturn ? Array(sueltas.prefix(1)) : sueltas)
                } else { reemplazar(i, sueltas) }
                return
            }
            // Publicaciones con varios videos adentro (carruseles): se bajan juntas.
            i.publicacionCompleta = true
        }
        i.estado = .enCola
        bombear()
    }

    private static func valido(_ s: String?) -> Bool {
        guard let s = s, let e = URL(string: s)?.scheme?.lowercased() else { return false }
        return e == "http" || e == "https"
    }

    private func reemplazar(_ i: Item, _ entradas: [[String: Any]]) {
        guard let k = items.firstIndex(where: { $0.id == i.id }) else { return }
        let nuevos = entradas.map { e -> Item in
            let n = Item(url: e["url"] as! String, estado: .enCola, base: i)
            llenar(n, e)
            if n.sitio.isEmpty { n.sitio = i.sitio }
            return n
        }
        items.replaceSubrange(k...k, with: nuevos)
        bombear()
    }

    private func llenar(_ i: Item, _ o: [String: Any]) {
        if let t = o["title"] as? String, !t.isEmpty { i.titulo = t }
        i.sitio = (o["extractor_key"] as? String) ?? (o["ie_key"] as? String) ?? ""
        let m = (o["thumbnail"] as? String)
            ?? ((o["thumbnails"] as? [[String: Any]])?.last?["url"] as? String)
        if let m = m { i.miniatura = URL(string: m) }
    }

    func bombear() {
        guard case .listo = Motor.shared.estado else { return }
        var libres = simultaneas - items.filter { $0.activo }.count
        for i in items.reversed() where i.estado == .enCola && libres > 0 {
            libres -= 1
            bajar(i)
        }
        let n = items.filter { $0.activo || $0.estado == .enCola }.count
        NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
        if n > 0, actividad == nil {
            actividad = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Descargando")
        } else if n == 0, let a = actividad {
            ProcessInfo.processInfo.endActivity(a); actividad = nil
        }
    }

    private func argumentos(_ i: Item) -> [String] {
        var a = comunes() + [
            "--no-simulate", "--newline", "--progress", "--no-quiet", "--progress-delta", "0.3",
            "--progress-template",
            "download:@@D|%(info.vcodec)s|%(info.acodec)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s",
            "--progress-template", "postprocess:@@P|%(progress.postprocessor)s|%(progress.status)s",
            "--print", "after_move:@@F|%(duration)s|%(filepath)s",
            "--no-mtime", "--concurrent-fragments", "4", "-P", i.trabajo.path,
            i.publicacionCompleta ? "--yes-playlist" : "--no-playlist",
            "-o", (i.publicacionCompleta ? "%(playlist_index)02d - " : "") + "%(title).150B.%(ext)s"]
        switch i.formato {
        case .mp4:
            a += ["-f", "bv*+ba/b", "-S", i.calidad.orden + ",vcodec:h264,acodec:aac",
                  "--merge-output-format", "mp4", "--remux-video", "mp4"]
        case .prores:
            a += ["-f", "bv*+ba/b", "-S", i.calidad.orden, "--merge-output-format", "mkv"]
        case .mp3:
            a += ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "320K"]
        case .wav:
            a += ["-f", "ba/b", "-x", "--audio-format", "wav"]
        }
        if i.subtitulos && i.formato.esVideo {
            a += ["--write-subs", "--sub-langs", "es.*,en.*", "--convert-subs", "srt"]
        }
        return a + ["--", i.url]
    }

    private func bajar(_ i: Item) {
        let c = Corredor()
        i.corredor = c
        i.estado = .bajando
        i.progreso = 0
        i.detalle = "Conectando…"
        let args = argumentos(i), trabajo = i.trabajo
        Thread.detachNewThread { [self] in
            let fm = FileManager.default
            var err = "", finales: [(URL, Double)] = []
            let candado = NSLock()
            defer { try? fm.removeItem(at: trabajo) }
            do {
                try fm.createDirectory(at: trabajo, withIntermediateDirectories: true)
                let rc = try c.correr(Motor.ytdlp, args, salida: { l in
                    if l.hasPrefix("@@F|") {
                        let p = l.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                        if p.count == 3 { finales.append((URL(fileURLWithPath: String(p[2])), Double(p[1]) ?? 0)) }
                    } else if l.hasPrefix("@@") { enMain { self.avance(i, l) } }
                }, errores: { l in candado.lock(); err += l + "\n"; candado.unlock() })
                if finales.isEmpty { throw Falla(Cola.explicar(err)) }
                if rc != 0 && !i.publicacionCompleta && !i.subtitulos { throw Falla(Cola.explicar(err)) }

                if i.formato == .prores {
                    for k in finales.indices { finales[k].0 = try prores(i, finales[k].0, finales[k].1) }
                }
                // Todo lo que quedó (video y subtítulos) pasa a la carpeta elegida, sin pisar nada.
                var principal: URL?
                for f in try fm.contentsOfDirectory(at: trabajo, includingPropertiesForKeys: nil) {
                    guard !["part", "ytdl", "temp"].contains(f.pathExtension) else { continue }
                    let dst = Cola.libre(i.carpeta.appendingPathComponent(f.lastPathComponent))
                    try fm.moveItem(at: f, to: dst)
                    if f.lastPathComponent == finales[0].0.lastPathComponent { principal = dst }
                }
                enMain {
                    i.archivo = principal
                    i.progreso = 1
                    i.detalle = ""
                    i.estado = .listo
                    self.bombear()
                }
            } catch {
                enMain {
                    if i.estado == .cancelado { self.bombear() } else { self.fallar(i, error.localizedDescription) }
                }
            }
        }
    }

    private func prores(_ i: Item, _ entrada: URL, _ duracion: Double) throws -> URL {
        let c = Corredor()
        var cancelado = false
        DispatchQueue.main.sync {
            cancelado = i.estado == .cancelado
            if !cancelado {
                i.corredor = c; i.estado = .convirtiendo; i.progreso = 0; i.detalle = "Convirtiendo a ProRes"
            }
        }
        if cancelado { throw Falla("Cancelado") }
        let salida = entrada.deletingPathExtension().deletingLastPathComponent()
            .appendingPathComponent(entrada.deletingPathExtension().lastPathComponent + " ProRes.mov")
        var err = ""
        let rc = try c.correr(Motor.ffmpeg, [
            "-y", "-nostdin", "-nostats", "-loglevel", "error", "-progress", "pipe:1", "-i", entrada.path,
            "-map", "0:v:0", "-map", "0:a:0?", "-c:v", "prores_ks", "-profile:v", "2", "-vendor", "apl0",
            "-pix_fmt", "yuv422p10le", "-c:a", "pcm_s16le", salida.path
        ], salida: { l in
            if duracion > 0, l.hasPrefix("out_time_us="), let us = Double(l.dropFirst(12)) {
                enMain { i.progreso = min(1, max(0, us / 1_000_000 / duracion)) }
            }
        }, errores: { err += $0 + "\n" })
        guard rc == 0 else { throw Falla("No se pudo convertir a ProRes. " + String(err.prefix(200))) }
        try FileManager.default.removeItem(at: entrada)
        return salida
    }

    private static func libre(_ u: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: u.path) else { return u }
        let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var n = 2
        while true {
            let v = u.deletingLastPathComponent()
                .appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : "." + ext))
            if !fm.fileExists(atPath: v.path) { return v }
            n += 1
        }
    }

    private func avance(_ i: Item, _ l: String) {
        guard i.estado == .bajando else { return }
        let p = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if p[0] == "@@P" {
            guard p.count > 2, p[2] == "started" else { return }
            switch p[1] {
            case "Merger": i.detalle = "Uniendo video y audio"
            case "ExtractAudio": i.detalle = "Convirtiendo audio"
            case "VideoRemuxer": i.detalle = "Dejándolo en MP4"
            default: break
            }
            return
        }
        guard p.count >= 8 else { return }
        let bajado = Double(p[3]) ?? 0, total = Double(p[4]) ?? Double(p[5]) ?? 0
        var f = total > 0 ? min(1, bajado / total) : 0
        // Video y audio suelen venir separados: el video ocupa el 90 % de la barra.
        if i.formato.esVideo {
            if p[2] == "none" { f *= 0.9 } else if p[1] == "none" { f = 0.9 + f * 0.1 }
        }
        i.progreso = f
        var t = total > 0 ? "\(Int(f * 100)) %" : Cola.peso(bajado)
        if let v = Double(p[6]) { t += " · " + Cola.peso(v) + "/s" }
        if let e = Double(p[7]), e > 0 { t += " · quedan " + Cola.tiempo(Int(e)) }
        i.detalle = t
    }

    static func peso(_ b: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }
    static func tiempo(_ s: Int) -> String {
        s >= 3600 ? "\(s / 3600) h \(s % 3600 / 60) min" : s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }

    static func explicar(_ e: String) -> String {
        // Solo cuentan los errores: los avisos de yt-dlp también mencionan DRM o cookies.
        let t = e.split(separator: "\n").filter { !$0.hasPrefix("WARNING") }.joined(separator: "\n").lowercased()
        func hay(_ s: String...) -> Bool { s.contains { t.contains($0) } }
        if hay("drm") { return "Este video está protegido con DRM y no se puede bajar." }
        if hay("unsupported url") { return "No encontré ningún video en ese enlace." }
        if hay("could not copy", "operation not permitted", "cookies database") {
            return "No pude leer la sesión del navegador. Prueba con otro en Ajustes, o dale a Bajadito Acceso total al disco."
        }
        if hay("sign in", "log in", "login", "cookies", "private") {
            return "El sitio pide iniciar sesión. Entra desde tu navegador y elígelo en Ajustes."
        }
        if hay("429", "too many requests") { return "El sitio está limitando las descargas. Espera un rato y reintenta." }
        if hay("getaddrinfo", "nodename nor", "network is unreachable", "timed out") {
            return "No hubo conexión con el sitio. Revisa tu internet y reintenta."
        }
        if hay("not available in your country", "geo") { return "El video no está disponible en tu país." }
        if hay("no space left") { return "No queda espacio en el disco." }
        let l = e.split(separator: "\n").last { $0.hasPrefix("ERROR") } ?? ""
        return l.isEmpty ? "No se pudo bajar. Prueba actualizando el motor en Ajustes."
                         : String(l.dropFirst(7).prefix(220))
    }

    private func fallar(_ i: Item, _ m: String) { i.detalle = m; i.estado = .error; bombear() }

    func cancelar(_ i: Item) {
        i.estado = .cancelado
        i.detalle = "Cancelado"
        i.corredor?.detener()
        bombear()
    }
    func reintentar(_ i: Item) {
        guard let k = items.firstIndex(where: { $0.id == i.id }) else { return }
        let n = Item(url: i.url, estado: .analizando, base: i)
        n.titulo = i.titulo; n.miniatura = i.miniatura; n.sitio = i.sitio
        items[k] = n
        analizar(n)
    }
    func quitar(_ i: Item) { items.removeAll { $0.id == i.id }; bombear() }
    func limpiar() { items.removeAll { $0.terminado } }
    func apagar() {
        for i in items where !i.terminado { i.estado = .cancelado; i.corredor?.detener() }
        for i in items { try? FileManager.default.removeItem(at: i.trabajo) }
    }
}

// MARK: - Interfaz

final class Pantalla: ObservableObject {
    static let shared = Pantalla()
    @Published var texto = ""
    @Published var aviso = ""
    @Published var ajustes = false
    @Published var actualizar = false
    @Published var encima = false

    func bajar() {
        let e = Cola.enlaces(texto)
        if e.isEmpty { aviso = "Pega un enlace que parta con http o https."; return }
        aviso = ""; texto = ""
        Cola.shared.agregar(e)
    }
    func pegar() {
        if let s = NSPasteboard.general.string(forType: .string) { texto = s }
        bajar()
    }
    /// Desde el marcador del navegador. Solo rellena el campo: descargar lo decide la persona.
    func recibir(_ u: URL) {
        guard u.scheme == "bajadito",
              let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems,
              let v = q.first(where: { $0.name == "url" })?.value, let e = Cola.enlaces(v).first else { return }
        texto = e
        aviso = "Enlace recibido. Aprieta Bajar para partir."
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct Principal: View {
    @ObservedObject var p = Pantalla.shared
    @ObservedObject var a = Ajustes.shared
    @ObservedObject var cola = Cola.shared
    @ObservedObject var motor = Motor.shared
    @ObservedObject var act = Actualizador.shared

    var body: some View {
        VStack(spacing: 0) {
            encabezado.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 14)
            Divider()
            if act.nueva != nil { AvisoVersionNueva(); Divider() }
            franjaMotor
            if cola.items.isEmpty { vacio } else { lista }
            Divider()
            pie.padding(.horizontal, 20).padding(.vertical, 9)
        }
        .frame(minWidth: 700, minHeight: 520)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(papaya, lineWidth: p.encima ? 3 : 0).padding(4))
        .onDrop(of: [UTType.url, UTType.plainText], isTargeted: $p.encima, perform: soltar)
        .sheet(isPresented: $p.ajustes) { VistaAjustes() }
        .sheet(isPresented: $p.actualizar) { VistaActualizar() }
        .tint(.papaya)
        .onOpenURL { p.recibir($0) }
    }

    private var encabezado: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Marca(alto: 26, punto: 16)
                Spacer()
                Button { p.ajustes = true } label: { Image(systemName: "gearshape").font(.system(size: 15)) }
                    .buttonStyle(.plain).help("Ajustes").accessibilityLabel("Ajustes")
            }
            HStack(spacing: 8) {
                TextField("Pega aquí el enlace del video", text: $p.texto)
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.secondary.opacity(0.35)))
                    .onSubmit { p.bajar() }
                if p.texto.isEmpty {
                    Button("Pegar y bajar") { p.pegar() }.buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button("Bajar") { p.bajar() }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
            if !p.aviso.isEmpty { Text(p.aviso).font(.callout).foregroundColor(.secondary) }
            HStack(spacing: 14) {
                Picker("Formato", selection: $a.formato) {
                    ForEach(Formato.allCases) { Text($0.nombre).tag($0) }
                }.frame(width: 235)
                if a.formato.esVideo {
                    Picker("Calidad", selection: $a.calidad) {
                        ForEach(Calidad.allCases) { Text($0.nombre).tag($0) }
                    }.frame(width: 165)
                    Toggle("Subtítulos", isOn: $a.subtitulos)
                }
                Spacer(minLength: 0)
                Button { a.elegirCarpeta() } label: {
                    Label(a.carpeta.lastPathComponent, systemImage: "folder").lineLimit(1)
                }.help("Guardar en " + a.carpeta.path)
            }
            if a.formato == .mp4 && a.calidad.sobreHD {
                Text("Sobre 1080p, YouTube entrega VP9 o AV1. Si lo vas a editar, elige ProRes.")
                    .font(.callout).foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var franjaMotor: some View {
        switch motor.estado {
        case .trabajando(let t, let f):
            VStack(alignment: .leading, spacing: 5) {
                Text(t).font(.callout)
                ProgressView(value: f).tint(papaya)
            }.padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
        case .error(let e):
            HStack {
                Text("Faltan componentes. " + e).font(.callout).foregroundColor(.red)
                Spacer()
                Button("Reintentar") { motor.instalar() }
            }.padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
        default: EmptyView()
        }
    }

    private var vacio: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.circle").font(.system(size: 42, weight: .light)).foregroundColor(papaya)
            Text("Arrastra un enlace hasta acá").font(.system(size: 16, weight: .semibold))
            Text("También puedes pegar varios juntos o una lista completa.").foregroundColor(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var lista: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(cola.items) { i in
                    Fila(i: i)
                    Divider().padding(.leading, 142)
                }
            }
        }.frame(maxHeight: .infinity)
    }

    private var pie: some View {
        HStack {
            BotonColaborar()
            Button { p.actualizar = true } label: { Label("Actualizar", systemImage: "arrow.triangle.2.circlepath") }
            Spacer()
            Text("Bajadito by Punto Papaya").font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.18))
            Spacer()
            Button("Limpiar terminados") { cola.limpiar() }.disabled(cola.items.isEmpty)
        }
    }

    private func soltar(_ ps: [NSItemProvider]) -> Bool {
        for x in ps {
            if x.canLoadObject(ofClass: URL.self) {
                _ = x.loadObject(ofClass: URL.self) { u, _ in
                    if let u = u { enMain { Cola.shared.agregar(Cola.enlaces(u.absoluteString)) } }
                }
            } else if x.canLoadObject(ofClass: String.self) {
                _ = x.loadObject(ofClass: String.self) { s, _ in
                    if let s = s { enMain { Cola.shared.agregar(Cola.enlaces(s)) } }
                }
            }
        }
        return true
    }
}

struct Fila: View {
    @ObservedObject var i: Item
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15))
                Image(systemName: i.formato.esVideo ? "film" : "waveform").foregroundColor(.secondary)
                if let m = i.miniatura {
                    AsyncImage(url: m) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                }
            }
            .frame(width: 108, height: 61).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 5) {
                Text(i.titulo).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                estado
            }
            Spacer(minLength: 8)
            botones
        }
        .padding(.horizontal, 20).padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if let f = i.archivo { NSWorkspace.shared.open(f) } }
    }

    private var datos: String {
        ([i.sitio, i.formato.nombre] + (i.formato.esVideo ? [i.calidad.nombre] : []))
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var estado: some View {
        switch i.estado {
        case .analizando:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Buscando el video…").foregroundColor(.secondary) }
        case .enCola: Text("En espera · " + datos).foregroundColor(.secondary)
        case .bajando, .convirtiendo:
            ProgressView(value: i.progreso).tint(papaya)
            Text(i.detalle).font(.callout).monospacedDigit().foregroundColor(.secondary)
        case .listo:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                Text("Listo · " + datos).foregroundColor(.secondary)
            }
        case .error: Text(i.detalle).foregroundColor(.red).lineLimit(3).textSelection(.enabled)
        case .cancelado: Text("Cancelado").foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var botones: some View {
        if i.terminado {
            if let f = i.archivo {
                icono("magnifyingglass", "Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) }
            } else {
                icono("arrow.clockwise", "Reintentar") { Cola.shared.reintentar(i) }
            }
            icono("xmark", "Quitar de la lista") { Cola.shared.quitar(i) }
        } else {
            icono("stop.fill", "Cancelar") { Cola.shared.cancelar(i) }
        }
    }

    private func icono(_ s: String, _ t: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: s).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(t).accessibilityLabel(t)
    }
}

struct VistaAjustes: View {
    @ObservedObject var a = Ajustes.shared
    @ObservedObject var motor = Motor.shared
    @ObservedObject var p = Pantalla.shared
    static let marcador = "javascript:location.href='bajadito://bajar?url='+encodeURIComponent(location.href)"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Ajustes").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                Picker("Usar mi sesión de", selection: $a.navegador) {
                    ForEach(Navegador.allCases) { Text($0.nombre).tag($0) }
                }.frame(width: 290)
                nota("Para videos que solo ves con tu cuenta iniciada. Las cookies se leen en tu Mac y se usan solo para pedirle el video al sitio.")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Motor de descarga (yt-dlp) " + motor.version)
                    Button("Buscar actualización") { motor.actualizar(silencioso: false) }.disabled(motor.ocupado)
                }
                nota(motor.aviso.isEmpty ? "Se revisa solo cada tres días. Si un sitio deja de funcionar, parte por acá." : motor.aviso)
            }
            VStack(alignment: .leading, spacing: 6) {
                Button("Copiar marcador para el navegador") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(VistaAjustes.marcador, forType: .string)
                }
                nota("Crea un marcador nuevo y pega esto como dirección. Al apretarlo en una página, el enlace llega a Bajadito.")
            }
            nota("Baja solo material tuyo o que tengas permiso de usar. Muchos sitios limitan las descargas en sus condiciones.")
            HStack { Spacer(); Button("Listo") { p.ajustes = false }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 470)
    }
    private func nota(_ t: String) -> some View {
        Text(t).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct VistaActualizar: View {
    @ObservedObject var p = Pantalla.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Actualizar").font(.title2.bold())
            SeccionActualizar(nota: "Bajadito revisa si hay una versión nueva cada vez que la abres. Si la hay, te avisa arriba y se actualiza con un clic.")
            HStack { Spacer(); Button("Cerrar") { p.actualizar = false }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 470).tint(.papaya)
    }
}

final class Delegado: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        Actualizador.shared.impedimento = {
            Cola.shared.hayActivas ? "Espera a que terminen las descargas y vuelve a intentarlo." : nil
        }
        Actualizador.shared.antesDeCerrar = { Pantalla.shared.ajustes = false; Pantalla.shared.actualizar = false }
        Actualizador.shared.alHallar = { NSApp.requestUserAttention(.informationalRequest) }
        Actualizador.shared.partir()
        let t = Timer(timeInterval: 86400, target: self, selector: #selector(revisarVersion), userInfo: nil, repeats: true)
        t.tolerance = 3600
        RunLoop.main.add(t, forMode: .common)
        Motor.shared.partir()
    }
    @objc private func revisarVersion() { Actualizador.shared.buscar(manual: false) }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !Cola.shared.hayActivas }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard Cola.shared.hayActivas else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "Hay descargas en curso"
        a.informativeText = "Si cierras ahora, se cancelan."
        a.addButton(withTitle: "Seguir bajando")
        a.addButton(withTitle: "Cerrar igual")
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) { Cola.shared.apagar() }
}

@main
struct BajaditoApp: App {
    @NSApplicationDelegateAdaptor(Delegado.self) var delegado
    var body: some Scene {
        Window("Bajadito", id: "principal") { Principal() }
            .defaultSize(width: 780, height: 600)
            .commands {
                CommandGroup(after: .appInfo) {
                    Button("Buscar actualizaciones…") {
                        Pantalla.shared.actualizar = true
                        Actualizador.shared.buscar(manual: true)
                    }
                    Button("Colaborar con Punto Papaya") { NSWorkspace.shared.open(urlColaborar) }
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Ajustes…") { Pantalla.shared.ajustes = true }.keyboardShortcut(",")
                }
            }
    }
}
