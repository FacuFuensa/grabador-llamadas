import AppKit
import Carbon.HIToolbox

/// Atajo global que no cuesta un permiso.
///
/// `NSEvent.addGlobalMonitorForEvents` necesita Monitoreo de Entrada: sería un cuarto
/// permiso TCC en una app cuya falla número uno de instalación ya es que alguien no tildó
/// una casilla. `RegisterEventHotKey` lo registra contra el WindowServer sin pedir nada.
/// Está deprecado hace más de una década y sigue siendo la única forma de hacer esto sin TCC.
///
/// Si la combinación ya está tomada por otra app, `RegisterEventHotKey` falla — pero no
/// dice quién la tiene, así que no hay forma de nombrarla. El aviso va en el título del
/// ítem del menú, no en una alerta: una alerta en cada arranque sería peor que el problema.
final class AtajoGlobal {

    private var referencia: EventHotKeyRef?
    private var manejador: EventHandlerRef?
    fileprivate let accion: () -> Void

    private static var registrados: [UInt32: AtajoGlobal] = [:]
    private static var siguienteID: UInt32 = 1

    /// Devuelve nil si la combinación ya está tomada.
    init?(tecla: UInt32, modificadores: UInt32, accion: @escaping () -> Void) {
        self.accion = accion

        let miID = AtajoGlobal.siguienteID
        AtajoGlobal.siguienteID += 1

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let instalado = InstallEventHandler(GetApplicationEventTarget(), despachar,
                                            1, &spec, nil, &manejador)
        guard instalado == noErr else { return nil }

        let identificador = EventHotKeyID(signature: OSType(0x47524243), id: miID) // 'GRBC'
        let registrado = RegisterEventHotKey(tecla, modificadores, identificador,
                                             GetApplicationEventTarget(), 0, &referencia)
        guard registrado == noErr, referencia != nil else {
            if let m = manejador { RemoveEventHandler(m) }
            return nil
        }
        AtajoGlobal.registrados[miID] = self
    }

    deinit {
        if let r = referencia { UnregisterEventHotKey(r) }
        if let m = manejador { RemoveEventHandler(m) }
    }
}

/// Tiene que ser una función C sin capturas, de ahí el registro estático por id.
private let despachar: EventHandlerUPP = { _, evento, _ in
    guard let evento else { return noErr }
    var id = EventHotKeyID()
    let leido = GetEventParameter(evento, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard leido == noErr else { return noErr }
    AtajoGlobal.despacharID(id.id)
    return noErr
}

extension AtajoGlobal {
    fileprivate static func despacharID(_ id: UInt32) {
        guard let atajo = registrados[id] else { return }
        DispatchQueue.main.async { atajo.accion() }
    }
}
