import AVFoundation
import ScreenCaptureKit
import AppKit

/// Captura audio del sistema + micrófono (y opcionalmente la pantalla) usando ScreenCaptureKit.
///
/// Se graban en PISTAS SEPARADAS a propósito:
///   sistema.m4a  -> lo que suena en la Mac (las voces de los demás)
///   mic.m4a      -> tu micrófono (tu voz)
/// Eso evita el drift de mezclar dos relojes en tiempo real y, sobre todo, permite
/// transcribir cada pista por separado y saber quién dijo qué.
/// Ambos writers arrancan su sesión en el MISMO timestamp, así los archivos quedan alineados.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {

    enum RecorderError: LocalizedError {
        case sinPermisoPantalla
        case sinPantallas
        case sinPermisoMicrofono

        var errorDescription: String? {
            switch self {
            case .sinPermisoPantalla:
                return "Falta el permiso de Grabación de Pantalla."
            case .sinPantallas:
                return "No se encontró ninguna pantalla para capturar."
            case .sinPermisoMicrofono:
                return "Falta el permiso de Micrófono."
            }
        }
    }

    private let cola = DispatchQueue(label: "com.facu.grabador.captura")

    private var stream: SCStream?
    private var carpeta: URL?
    private var conPantalla = false

    // Un único origen de tiempo para todos los writers -> pistas alineadas.
    private var sessionStart: CMTime?

    private var sistemaWriter: AVAssetWriter?
    private var sistemaInput: AVAssetWriterInput?
    private var micWriter: AVAssetWriter?
    private var micInput: AVAssetWriterInput?
    private var videoWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?

    private(set) var muestrasSistema = 0
    private(set) var muestrasMic = 0
    private(set) var muestrasVideo = 0
    private(set) var ultimoError: String?
    /// Segundos entre el tiempo cero de la sesión y la primera muestra real de cada pista.
    /// AVAssetWriter no conserva ese hueco como silencio, así que lo aplicamos después con ffmpeg.
    private(set) var offsets: [String: Double] = [:]

    // Los frames sin cambios se descartan (archivo mucho más chico), pero eso deja el
    // track de video más corto que el audio si la pantalla quedó quieta al final.
    // Guardamos el último frame para reponerlo al cerrar.
    private var ultimoFrame: CMSampleBuffer?
    private var ultimoFramePTS: CMTime = .invalid
    private var ultimaPTS: CMTime = .invalid

    private(set) var grabando = false
    private(set) var inicio: Date?

    /// Se llama si la captura muere sola (p.ej. se revoca el permiso).
    var onFalloInesperado: ((Error) -> Void)?

    // MARK: - Permisos

    /// Pide el permiso de micrófono. Devuelve si quedó concedido.
    static func pedirPermisoMicrofono() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    // MARK: - Arranque

    func empezar(carpeta: URL, conPantalla: Bool) async throws {
        guard !grabando else { return }

        self.carpeta = carpeta
        self.conPantalla = conPantalla
        self.sessionStart = nil
        self.muestrasSistema = 0
        self.muestrasMic = 0
        self.muestrasVideo = 0
        self.ultimoError = nil

        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)

        // Esta llamada es la que dispara / verifica el permiso de Grabación de Pantalla.
        let contenido: SCShareableContent
        do {
            contenido = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: false
            )
        } catch {
            throw RecorderError.sinPermisoPantalla
        }

        guard let pantalla = contenido.displays.first else {
            throw RecorderError.sinPantallas
        }

        // Nos excluimos a nosotros mismos para no capturar nuestros propios sonidos.
        let apps = contenido.applications.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filtro = SCContentFilter(display: pantalla, excludingApplications: apps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = !CommandLine.arguments.contains("--incluir-propio-audio")
        config.sampleRate = 48_000
        config.channelCount = 2
        // macOS 15+: el micrófono entra por el mismo stream, ya alineado con el audio del sistema.
        config.captureMicrophone = true
        config.microphoneCaptureDeviceID = nil // dispositivo de entrada por defecto

        if conPantalla {
            let escala = NSScreen.main?.backingScaleFactor ?? 2.0
            let anchoPx = Double(pantalla.width) * escala
            let altoPx = Double(pantalla.height) * escala
            // Capamos a 1920 de ancho: alcanza para leer una pantalla compartida y no infla el archivo.
            let factor = min(1.0, 1920.0 / anchoPx)
            config.width = Int((anchoPx * factor).rounded(.down) / 2) * 2   // par, lo pide H.264
            config.height = Int((altoPx * factor).rounded(.down) / 2) * 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.showsCursor = true
            config.queueDepth = 6
        } else {
            // Sin pantalla igual hace falta un filtro de display; pedimos el video más chico posible
            // y directamente no enganchamos la salida .screen.
            config.width = 128
            config.height = 72
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.showsCursor = false
            config.queueDepth = 3
        }

        let stream = SCStream(filter: filtro, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: cola)
        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: cola)
        if conPantalla {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: cola)
        }

        try await stream.startCapture()

        self.stream = stream
        self.grabando = true
        self.inicio = Date()
    }

    // MARK: - Parada

    /// Corta la captura y cierra los archivos. Devuelve la carpeta con la grabación.
    @discardableResult
    func parar() async -> URL? {
        guard grabando else { return nil }
        grabando = false

        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil

        // Cerramos los writers en la cola de captura para no pisar appends en vuelo.
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            cola.async {
                self.estirarVideoHastaElFinal()
                let grupo = DispatchGroup()
                for (w, i) in [(self.sistemaWriter, self.sistemaInput),
                               (self.micWriter, self.micInput),
                               (self.videoWriter, self.videoInput)] {
                    guard let w, let i, w.status == .writing else { continue }
                    i.markAsFinished()
                    grupo.enter()
                    w.finishWriting {
                        if w.status == .failed {
                            self.ultimoError = w.error?.localizedDescription ?? "writer falló"
                        }
                        grupo.leave()
                    }
                }
                grupo.wait()
                cont.resume()
            }
        }

        sistemaWriter = nil; sistemaInput = nil
        micWriter = nil; micInput = nil
        videoWriter = nil; videoInput = nil
        inicio = nil

        if let c = carpeta, !offsets.isEmpty {
            let pares = offsets.map { "  \"\($0.key)\": \(String(format: "%.3f", $0.value))" }.sorted()
            let json = "{\n" + pares.joined(separator: ",\n") + "\n}\n"
            try? json.write(to: c.appendingPathComponent("tiempos.json"), atomically: true, encoding: .utf8)
        }
        offsets = [:]
        ultimoFrame = nil
        ultimoFramePTS = .invalid
        ultimaPTS = .invalid

        let c = carpeta
        carpeta = nil
        return c
    }

    /// Repone el último frame en el instante final para que el video dure lo mismo que el audio.
    private func estirarVideoHastaElFinal() {
        guard let i = videoInput, let w = videoWriter, w.status == .writing,
              let frame = ultimoFrame, ultimoFramePTS.isValid, ultimaPTS.isValid else { return }
        let hueco = CMTimeGetSeconds(ultimaPTS - ultimoFramePTS)
        guard hueco > 0.1, i.isReadyForMoreMediaData else { return }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: ultimaPTS,
            decodeTimeStamp: .invalid
        )
        var copia: CMSampleBuffer?
        let ok = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: frame,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &copia
        )
        if ok == noErr, let copia { i.append(copia) }
        ultimoFrame = nil
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard grabando else { return }
        DispatchQueue.main.async { self.onFalloInesperado?(error) }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard grabando, CMSampleBufferIsValid(buffer), buffer.numSamples > 0 else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)

        if !ultimaPTS.isValid || pts > ultimaPTS { ultimaPTS = pts }

        // El primer buffer de CUALQUIER tipo fija el tiempo cero de todas las pistas.
        if sessionStart == nil {
            guard pts.isValid && pts.isNumeric else { return }
            sessionStart = pts
        }

        switch type {
        case .audio:
            muestrasSistema += 1
            escribirAudio(buffer, writer: &sistemaWriter, input: &sistemaInput, nombre: "sistema.m4a")
        case .microphone:
            muestrasMic += 1
            escribirAudio(buffer, writer: &micWriter, input: &micInput, nombre: "mic.m4a")
        case .screen:
            muestrasVideo += 1
            escribirVideo(buffer)
        @unknown default:
            break
        }
    }

    // MARK: - Escritura

    private func escribirAudio(_ buffer: CMSampleBuffer,
                               writer: inout AVAssetWriter?,
                               input: inout AVAssetWriterInput?,
                               nombre: String) {
        if writer == nil {
            guard let carpeta,
                  let formato = CMSampleBufferGetFormatDescription(buffer),
                  let inicio = sessionStart else { return }
            do {
                let url = carpeta.appendingPathComponent(nombre)
                try? FileManager.default.removeItem(at: url)
                let w = try AVAssetWriter(outputURL: url, fileType: .m4a)

                let asbd = formato.audioStreamBasicDescription
                let canales = max(1, min(2, Int(asbd?.mChannelsPerFrame ?? 2)))
                let rate = (asbd?.mSampleRate ?? 48_000) > 0 ? (asbd?.mSampleRate ?? 48_000) : 48_000

                // Sin AVEncoderBitRateKey y sin sourceFormatHint a propósito: el micrófono
                // puede llegar en 24 kHz mono, y forzar un bitrate ahí hace que el encoder
                // rechace la combinación con "Cannot Encode Media". Dejamos que AVFoundation
                // elija un bitrate válido para el formato de origen.
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: canales,
                    AVSampleRateKey: rate
                ]
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
                i.expectsMediaDataInRealTime = true
                guard w.canAdd(i) else {
                    ultimoError = "canAdd falló \(nombre) ch=\(canales) sr=\(rate)"
                    return
                }
                w.add(i)
                guard w.startWriting() else {
                    ultimoError = "startWriting falló \(nombre) ch=\(canales) sr=\(rate): \(w.error?.localizedDescription ?? "?")"
                    return
                }
                w.startSession(atSourceTime: inicio)
                writer = w
                input = i
                let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
                offsets[(nombre as NSString).deletingPathExtension] = max(0, CMTimeGetSeconds(pts - inicio))
            } catch {
                ultimoError = "crear \(nombre): \(error.localizedDescription)"
                return
            }
        }

        guard let w = writer, let i = input else { return }
        guard w.status == .writing else {
            ultimoError = "\(nombre) status=\(w.status.rawValue) \(w.error?.localizedDescription ?? "")"
            return
        }
        guard i.isReadyForMoreMediaData else { return }
        if !i.append(buffer) {
            ultimoError = "append \(nombre): \(w.error?.localizedDescription ?? "desconocido")"
        }
    }

    private func escribirVideo(_ buffer: CMSampleBuffer) {
        // SCK manda frames "idle" sin imagen cuando la pantalla no cambió; esos se descartan.
        guard let adjuntos = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = adjuntos.first?[.status] as? Int,
              let estado = SCFrameStatus(rawValue: raw),
              estado == .complete,
              CMSampleBufferGetImageBuffer(buffer) != nil else { return }

        if videoWriter == nil {
            guard let carpeta,
                  let formato = CMSampleBufferGetFormatDescription(buffer),
                  let inicio = sessionStart else { return }
            do {
                let url = carpeta.appendingPathComponent("pantalla.mov")
                try? FileManager.default.removeItem(at: url)
                let w = try AVAssetWriter(outputURL: url, fileType: .mov)

                let dims = CMVideoFormatDescriptionGetDimensions(formato)
                let settings: [String: Any] = [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: Int(dims.width),
                    AVVideoHeightKey: Int(dims.height),
                    AVVideoCompressionPropertiesKey: [
                        AVVideoAverageBitRateKey: 6_000_000,
                        AVVideoMaxKeyFrameIntervalKey: 60
                    ]
                ]
                let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
                i.expectsMediaDataInRealTime = true
                guard w.canAdd(i) else { return }
                w.add(i)
                guard w.startWriting() else { return }
                w.startSession(atSourceTime: inicio)
                videoWriter = w
                videoInput = i
                let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
                offsets["pantalla"] = max(0, CMTimeGetSeconds(pts - inicio))
            } catch {
                return
            }
        }

        guard let w = videoWriter, let i = videoInput, w.status == .writing, i.isReadyForMoreMediaData else { return }
        i.append(buffer)
        ultimoFrame = buffer
        ultimoFramePTS = CMSampleBufferGetPresentationTimeStamp(buffer)
    }
}
