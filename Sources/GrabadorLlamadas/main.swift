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
