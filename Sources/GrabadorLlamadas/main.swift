import AppKit
import AVFoundation
import Foundation

// En top-level code los globals se inicializan al ejecutarse esta línea:
// tiene que estar antes de cualquier uso de `argumentos`.
let argumentos = CommandLine.arguments

// Diagnóstico: dice si falta algo para poder grabar.
// Se corre con `open -a "Grabador de Llamadas" --args --chequear` para que macOS lo evalúe
// con la identidad de la app y no con la del terminal que lo lanza.
if argumentos.contains("--chequear") {
    let items = Diagnostico.correr()
    let texto = Diagnostico.texto(items)
    print(texto, terminator: "")
    let soporte = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/GrabadorLlamadas")
    try? FileManager.default.createDirectory(at: soporte, withIntermediateDirectories: true)
    try? texto.write(to: soporte.appendingPathComponent("chequeo.txt"), atomically: true, encoding: .utf8)
    exit(items.contains { !$0.ok } ? 1 : 0)
}

// Guarda el token de la captura rápida en el Keychain leyéndolo de stdin, para que nunca
// aparezca en `ps` ni en el historial del shell:
//   printf '%s' "$TOKEN" | "/Applications/Grabador de Llamadas.app/Contents/MacOS/GrabadorLlamadas" --guardar-token
if argumentos.contains("--guardar-token") {
    let crudo = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    do {
        try Llavero.guardarToken(crudo)
        print("token guardado en el Keychain (servicio \(Llavero.servicio))")
        exit(0)
    } catch {
        FileHandle.standardError.write("ERROR: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

// Captura rápida sin interfaz, para poder verificar la instalación de punta a punta:
//   GrabadorLlamadas --capturar --texto "ops probando" [--proyecto cero-ops] [--sin-mandar]
// Sin --sin-mandar el pendiente entra DE VERDAD al Tablero, que es lo único que prueba que
// el token sirve.
if argumentos.contains("--capturar") {
    // NSScreen necesita la app inicializada, aunque no lleguemos a correr el run loop.
    NSApplication.shared.setActivationPolicy(.accessory)

    func opcion(_ nombre: String) -> String? {
        guard let i = argumentos.firstIndex(of: nombre), i + 1 < argumentos.count else { return nil }
        return argumentos[i + 1]
    }
    let textoNota = (opcion("--texto") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let mandar = !argumentos.contains("--sin-mandar")
    let fm = FileManager.default

    var informe = ""
    var codigo: Int32 = 0

    try? fm.removeItem(at: Captura.borrador)
    if let foto = Captura.sacarFoto(en: Captura.borrador) {
        let bytes = (try? fm.attributesOfItem(atPath: foto.path)[.size] as? Int) ?? 0
        informe += "OK    captura — \(foto.lastPathComponent), \(bytes) bytes\n"
    } else {
        informe += "FALTA captura — revisá el permiso de Grabación de Pantalla y reabrí la app\n"
        codigo = 1
    }
    informe += "      autor: \(Config.autor ?? "(ninguno: agregá AUTOR al config)")\n"
    informe += "      cockpit: \(Config.urlCockpit ?? "(falta CERO_OPS_URL en el config)")\n"
    informe += "      token: \(Llavero.leerToken() == nil ? "FALTA en el Keychain" : "guardado")\n"

    do {
        let carpeta = try Captura.encolar(texto: textoNota, proyecto: opcion("--proyecto"))
        if mandar {
            switch Captura.subir(carpeta: carpeta) {
            case .subida:
                informe += "OK    envío — el pendiente ya está en el Tablero\n"
            case .rechazada(let detalle):
                informe += "FALTA envío — el server lo rechazó: \(detalle)\n"
                codigo = 1
            case .reintentar(let detalle):
                informe += "FALTA envío — no se pudo llegar, queda en la cola: \(detalle)\n"
                codigo = 1
            case .sinConfigurar:
                informe += "FALTA envío — falta CERO_OPS_URL o el token del Keychain\n"
                codigo = 1
            }
        } else {
            // Se borra: si quedara en la cola, la app la subiría sola al abrirse y
            // --sin-mandar dejaría de significar lo que dice.
            informe += "OK    envío omitido por --sin-mandar (el material se descartó)\n"
            try? fm.removeItem(at: carpeta)
        }
    } catch {
        informe += "FALTA no se pudo armar la nota — \(error.localizedDescription)\n"
        codigo = 1
    }

    print(informe, terminator: "")
    // Lanzado con `open` no hay stdout visible; dejamos el informe en disco.
    try? fm.createDirectory(at: Config.soporte, withIntermediateDirectories: true)
    try? informe.write(to: Config.soporte.appendingPathComponent("ultima-captura.txt"),
                       atomically: true, encoding: .utf8)
    exit(codigo)
}

// Modo headless para probar o scriptear:
//   GrabadorLlamadas --grabar 20 [--pantalla] [--salida /ruta/carpeta]

if let i = argumentos.firstIndex(of: "--grabar"),
   i + 1 < argumentos.count,
   let segundos = Double(argumentos[i + 1]) {

    let conPantalla = argumentos.contains("--pantalla")
    let carpeta: URL = {
        if let j = argumentos.firstIndex(of: "--salida"), j + 1 < argumentos.count {
            return URL(fileURLWithPath: argumentos[j + 1])
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH-mm"
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Grabaciones de llamadas")
            .appendingPathComponent(fmt.string(from: Date()))
    }()

    let recorder = Recorder()
    let semaforo = DispatchSemaphore(value: 0)
    var codigo: Int32 = 0

    Task {
        do {
            let mic = await Recorder.pedirPermisoMicrofono()
            print("permiso micrófono: \(mic ? "concedido" : "DENEGADO") (status=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue))")
            if let d = AVCaptureDevice.default(for: .audio) {
                print("entrada por defecto: \(d.localizedName) [\(d.uniqueID)] enUso=\(d.isInUseByAnotherApplication)")
            } else {
                print("entrada por defecto: NINGUNA")
            }
            try await recorder.empezar(carpeta: carpeta, conPantalla: conPantalla)
            print("grabando \(Int(segundos))s -> \(carpeta.path)")
            try await Task.sleep(nanoseconds: UInt64(segundos * 1_000_000_000))
            let m = (recorder.muestrasSistema, recorder.muestrasMic, recorder.muestrasVideo)
            _ = await recorder.parar()
            print("buffers -> sistema:\(m.0) mic:\(m.1) video:\(m.2)")
            if let e = recorder.ultimoError { print("ultimoError: \(e)") }
            print("listo")
        } catch {
            let msg = "ERROR: \(error.localizedDescription)\n"
            FileHandle.standardError.write(msg.data(using: .utf8)!)
            // Lanzado con `open` no hay stderr visible; dejamos rastro en disco.
            let soporte = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/GrabadorLlamadas")
            try? FileManager.default.createDirectory(at: soporte, withIntermediateDirectories: true)
            try? msg.write(to: soporte.appendingPathComponent("ultimo-error.txt"),
                           atomically: true, encoding: .utf8)
            codigo = 1
        }
        semaforo.signal()
    }

    if semaforo.wait(timeout: .now() + segundos + 30) == .timedOut {
        FileHandle.standardError.write("ERROR: se colgó la grabación\n".data(using: .utf8)!)
        codigo = 1
    }
    exit(codigo)
}

// Modo normal: sólo barra de menú, sin ícono en el Dock.
let app = NSApplication.shared
let delegado = AppDelegate()
app.delegate = delegado
app.setActivationPolicy(.accessory)
app.run()
