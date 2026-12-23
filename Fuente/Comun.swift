// Marca y actualización compartidas por las apps de Punto Papaya.
// Sigue a Limpiecito: mismo punto, logotipo, botón Colaborar y Releases de GitHub.
// Sin @State a propósito: en los SDK nuevos es un macro que pide Xcode completo.

import SwiftUI
import AppKit

func infoApp(_ clave: String) -> String { (Bundle.main.infoDictionary?[clave] as? String) ?? "" }
let appNombre = infoApp("CFBundleName")
let appVersion = infoApp("CFBundleShortVersionString")
let urlColaborar = URL(string: "https://link.mercadopago.cl/puntopapaya")!

func enMain(_ f: @escaping () -> Void) {
    if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) }
}

struct Falla: LocalizedError {
    let texto: String
    init(_ t: String) { texto = t }
    var errorDescription: String? { texto }
}

// MARK: - Marca

extension Color {
    static let papaya = Color(red: 0.97, green: 0.45, blue: 0.27)
}

/// El punto papaya
struct PuntoPapaya: View {
    var tamano: CGFloat = 14
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.56, blue: 0.36), Color.papaya],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: tamano, height: tamano)
    }
}

/// El nombre en Spot Italic. Se dibuja como imagen al compilar, así la fuente no viaja dentro de la app.
struct Logotipo: View {
    var alto: CGFloat = 24
    static let imagen: NSImage? = Bundle.main.image(forResource: "logotipo")

    var body: some View {
        if let img = Logotipo.imagen {
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: alto)
                .accessibilityLabel(appNombre)
        } else {
            Text(appNombre).font(.system(size: alto * 0.9, weight: .heavy).italic())
        }
    }
}

struct Marca: View {
    var alto: CGFloat = 24
    var punto: CGFloat = 15
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            PuntoPapaya(tamano: punto)
            Logotipo(alto: alto)
        }
    }
}

struct BotonColaborar: View {
    var body: some View {
        Button { NSWorkspace.shared.open(urlColaborar) } label: {
            Label("Colaborar", systemImage: "heart.fill")
        }
        .help("\(appNombre) es gratis. Si te sirve, puedes apoyar a Punto Papaya.")
    }
}

// MARK: - GitHub Releases

struct GHArchivo: Decodable {
    let name: String
    let browser_download_url: String
}

struct GHRelease: Decodable {
    let tag_name: String
    let html_url: String
    let assets: [GHArchivo]
    var dmg: GHArchivo? { assets.first { $0.name == appNombre + ".dmg" } }
}

final class Actualizador: ObservableObject {
    static let shared = Actualizador()
    @Published var nueva: GHRelease?
    @Published var buscando = false
    @Published var instalando = false
    @Published var mensaje = ""

    /// Devuelve un motivo cuando no conviene cerrar la app en ese momento.
    var impedimento: () -> String? = { nil }
    /// Qué hacer la primera vez que aparece una versión nueva.
    var alHallar: () -> Void = {}
    /// Cierra hojas abiertas: macOS no deja terminar una app que tiene una.
    var antesDeCerrar: () -> Void = {}

    static func numeros(_ v: String) -> [Int] {
        v.split(separator: ".").map { parte in Int(parte.filter { $0.isNumber }) ?? 0 }
    }

    static func esMayor(_ a: String, que b: String) -> Bool {
        let x = numeros(a), y = numeros(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Al abrir: revisa si la última actualización de verdad quedó instalada y busca una nueva.
    func partir() {
        let d = UserDefaults.standard
        if let v = d.string(forKey: "actualizandoA") {
            d.removeObject(forKey: "actualizandoA")
            if Actualizador.esMayor(v, que: appVersion) {
                mensaje = "La actualización no se pudo instalar. Descarga el .dmg y reemplaza la app en Aplicaciones."
            }
        }
        buscar(manual: false)
    }

    func buscar(manual: Bool) {
        guard !buscando, !instalando else { return }
        buscando = true
        if manual { mensaje = "" }
        Task.detached { [self] in
            var hallada: GHRelease?
            var texto = ""
            do {
                let repo = infoApp("PapayaRepo")
                var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
                r.timeoutInterval = 15
                r.cachePolicy = .reloadIgnoringLocalCacheData
                r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                r.setValue("\(appNombre)/\(appVersion)", forHTTPHeaderField: "User-Agent")
                let (datos, resp) = try await URLSession.shared.data(for: r)
                let codigo = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if codigo == 404 {
                    texto = "Todavía no hay versiones publicadas en GitHub."
                } else if codigo != 200 {
                    texto = "GitHub no respondió bien (\(codigo)). Prueba más tarde."
                } else {
                    let rel = try JSONDecoder().decode(GHRelease.self, from: datos)
                    if Actualizador.esMayor(rel.tag_name, que: appVersion) {
                        if rel.dmg != nil {
                            hallada = rel
                            texto = "Hay una versión nueva: \(rel.tag_name)."
                        } else {
                            texto = "La versión \(rel.tag_name) todavía no tiene su \(appNombre).dmg."
                        }
                    } else {
                        texto = "Tienes la última versión (\(appVersion))."
                    }
                }
            } catch {
                texto = "No pude revisar si hay versiones nuevas. Revisa tu conexión a internet."
            }
            let h = hallada, t = texto
            enMain {
                self.buscando = false
                if let r = h {
                    self.nueva = r
                    // Cada versión se avisa sola una vez; después queda en el menú o en la franja de arriba.
                    let d = UserDefaults.standard
                    if !manual, d.string(forKey: "versionAvisada") != r.tag_name {
                        d.set(r.tag_name, forKey: "versionAvisada")
                        self.alHallar()
                    }
                }
                if manual { self.mensaje = t }
            }
        }
    }

    func instalar() {
        guard !instalando, let r = nueva, let a = r.dmg, let u = URL(string: a.browser_download_url) else { return }
        if let m = noSePuede() { mensaje = m; return }
        instalando = true
        mensaje = "Descargando \(appNombre) \(r.tag_name)…"
        Task.detached { [self] in
            do {
                let (tmp, resp) = try await URLSession.shared.download(from: u)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Falla("GitHub no entregó el archivo.") }
                let carpeta = try Actualizador.carpetaTemporal()
                let dmg = carpeta.appendingPathComponent("nueva.dmg")
                try FileManager.default.moveItem(at: tmp, to: dmg)
                try self.preparar(dmg, carpeta)
            } catch { self.fallo(error) }
        }
    }

    func elegirArchivo() {
        if let m = noSePuede() { mensaje = m; return }
        let p = NSOpenPanel()
        p.title = "Elige el \(appNombre).dmg nuevo"
        p.prompt = "Actualizar"
        p.allowsMultipleSelection = false
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        guard u.pathExtension.lowercased() == "dmg" else { mensaje = "Tiene que ser un archivo .dmg."; return }
        instalando = true
        Task.detached { [self] in
            do { try self.preparar(u, try Actualizador.carpetaTemporal()) } catch { self.fallo(error) }
        }
    }

    // MARK: Instalación

    private func fallo(_ e: Error) {
        enMain {
            self.instalando = false
            self.mensaje = "No pude instalar la actualización. " + e.localizedDescription
        }
    }

    private func noSePuede() -> String? {
        if let m = impedimento() { return m }
        let app = Bundle.main.bundlePath
        let carpeta = (app as NSString).deletingLastPathComponent
        if app.hasPrefix("/Volumes/") || app.contains("/AppTranslocation/") {
            return "Primero arrastra \(appNombre) a Aplicaciones y ábrela desde ahí."
        }
        if !FileManager.default.isWritableFile(atPath: carpeta) {
            return "Tu usuario no puede cambiar apps en \(carpeta). Pídele a un administrador que instale el .dmg."
        }
        return nil
    }

    private static func carpetaTemporal() throws -> URL {
        let t = FileManager.default.temporaryDirectory.appendingPathComponent("papaya-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: t, withIntermediateDirectories: true)
        return t
    }

    private static func correr(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let tubo = Pipe()
        p.standardOutput = tubo
        p.standardError = tubo
        try p.run()
        let d = tubo.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Falla(String(decoding: d, as: UTF8.self)) }
    }

    /// Saca la app del .dmg y comprueba que sea la misma app y que esté íntegra.
    private func preparar(_ dmg: URL, _ carpeta: URL) throws {
        enMain { self.mensaje = "Instalando…" }
        let montaje = carpeta.appendingPathComponent("montaje")
        let copia = carpeta.appendingPathComponent(appNombre + ".app")
        try FileManager.default.createDirectory(at: montaje, withIntermediateDirectories: true)
        try Actualizador.correr("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", montaje.path, dmg.path])
        do {
            defer { try? Actualizador.correr("/usr/bin/hdiutil", ["detach", montaje.path, "-force"]) }
            let origen = montaje.appendingPathComponent(appNombre + ".app")
            guard FileManager.default.fileExists(atPath: origen.path) else { throw Falla("Ese .dmg no trae \(appNombre).") }
            try Actualizador.correr("/usr/bin/ditto", [origen.path, copia.path])
        }
        guard let b = Bundle(url: copia), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw Falla("La app de ese .dmg no es \(appNombre).")
        }
        try Actualizador.correr("/usr/bin/codesign", ["--verify", "--deep", copia.path])
        let version = (b.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        enMain { self.reemplazar(copia, carpeta, version) }
    }

    /// Un proceso aparte espera a que la app se cierre, la reemplaza y la abre. Si algo falla, vuelve la anterior.
    static let guion = """
        while /bin/kill -0 "$3" 2>/dev/null; do /bin/sleep 0.3; done
        if /bin/mv "$1" "$4/anterior.app"; then
          if /usr/bin/ditto "$2" "$1"; then
            /usr/bin/xattr -dr com.apple.quarantine "$1" 2>/dev/null
            /bin/rm -rf "$4"
          else
            /bin/rm -rf "$1"
            /bin/mv "$4/anterior.app" "$1"
          fi
        fi
        /usr/bin/open "$1"
        """

    private func reemplazar(_ app: URL, _ carpeta: URL, _ version: String) {
        if let m = impedimento() { instalando = false; mensaje = m; return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        p.arguments = ["/bin/bash", "-c", Actualizador.guion, "papaya", Bundle.main.bundlePath, app.path,
                       String(ProcessInfo.processInfo.processIdentifier), carpeta.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { fallo(error); return }
        UserDefaults.standard.set(version, forKey: "actualizandoA")
        mensaje = "Listo. Reiniciando \(appNombre)…"
        antesDeCerrar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { exit(0) }
    }
}

// MARK: - Vistas de actualización

struct SeccionActualizar: View {
    @ObservedObject var act = Actualizador.shared
    let nota: String

    init(nota: String) { self.nota = nota }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Versión instalada: \(appVersion)").font(.headline)
            Text(nota).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let r = act.nueva {
                    Button { act.instalar() } label: {
                        Label(act.instalando ? "Actualizando…" : "Actualizar a \(r.tag_name)",
                              systemImage: "arrow.down.circle")
                    }.buttonStyle(.borderedProminent)
                } else {
                    Button { act.buscar(manual: true) } label: {
                        Label(act.buscando ? "Buscando…" : "Buscar actualizaciones",
                              systemImage: "arrow.triangle.2.circlepath")
                    }.buttonStyle(.borderedProminent).disabled(act.buscando)
                }
                Button { act.elegirArchivo() } label: { Label("Elegir archivo…", systemImage: "folder") }
                    .help("Instalar desde un \(appNombre).dmg que ya descargaste")
            }.disabled(act.instalando)
            if !act.mensaje.isEmpty {
                HStack(spacing: 8) {
                    if act.instalando { ProgressView().controlSize(.small) }
                    Text(act.mensaje).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.tint(.papaya)
    }
}

struct AvisoVersionNueva: View {
    @ObservedObject var act = Actualizador.shared
    var body: some View {
        if let r = act.nueva {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.papaya)
                Text(act.mensaje.isEmpty ? "Hay una versión nueva de \(appNombre) (\(r.tag_name))." : act.mensaje)
                    .font(.callout)
                Spacer()
                Button("Ver novedades") { if let u = URL(string: r.html_url) { NSWorkspace.shared.open(u) } }
                Button(act.instalando ? "Actualizando…" : "Actualizar ahora") { act.instalar() }
                    .buttonStyle(.borderedProminent).disabled(act.instalando)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Color.papaya.opacity(0.12))
        }
    }
}
