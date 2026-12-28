import AppKit
import ApplicationServices

/// Ses tuşlarını macOS'tan önce yakalar. Tuşu macOS görmeyince kendi göstergesini de çizmez.
@MainActor
final class SesTuslari {
    enum Tus { case ac, kis, sustur }

    /// Tuşu biz işlediysek true döner. false ise tuş macOS'a kalır.
    var bas: ((Tus) -> Bool)?
    var durumDegisti: ((Bool) -> Void)?
    private var kanca: CFMachPort?
    private var kaynak: CFRunLoopSource?
    private var zamanlayici: Timer?
    /// Basılışı bizim işlediğimiz tuşların bırakılışı da macOS'a gitmez.
    private var tutulan: Set<Int> = []

    static var izinVar: Bool { AXIsProcessTrusted() }

    static func izinIste() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let u = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(u) }
    }

    /// İzin sonradan verilirse yeniden açmaya gerek kalmadan devreye girer.
    func basla() {
        dene()
        guard kanca == nil else { return }
        let z = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.dene() } }
        z.tolerance = 2
        RunLoop.main.add(z, forMode: .common)
        zamanlayici = z
    }

    private func dene() {
        guard kanca == nil, Self.izinVar else { return }
        let ben = Unmanaged.passUnretained(self).toOpaque()
        // 14: ses, parlaklık ve medya tuşlarının geldiği olay türü.
        guard let k = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(1 << 14), callback: { _, tur, olay, ref in
            guard let ref else { return Unmanaged.passUnretained(olay) }
            let s = Unmanaged<SesTuslari>.fromOpaque(ref).takeUnretainedValue()
            if tur == .tapDisabledByTimeout || tur == .tapDisabledByUserInput {
                MainActor.assumeIsolated { s.yenidenAc() }
                return Unmanaged.passUnretained(olay)
            }
            guard tur.rawValue == 14, let n = NSEvent(cgEvent: olay), n.subtype.rawValue == 8 else { return Unmanaged.passUnretained(olay) }
            let veri = n.data1
            let secenek = olay.flags.contains(.maskAlternate) && !olay.flags.contains(.maskShift)
            let yut = MainActor.assumeIsolated { s.geldi(veri, secenek) }
            return yut ? nil : Unmanaged.passUnretained(olay)
        }, userInfo: ben) else { return }
        kanca = k
        let y = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, k, 0)
        kaynak = y
        CFRunLoopAddSource(CFRunLoopGetMain(), y, .commonModes)
        CGEvent.tapEnable(tap: k, enable: true)
        zamanlayici?.invalidate()
        zamanlayici = nil
        durumDegisti?(true)
    }

    private func yenidenAc() { if let k = kanca { CGEvent.tapEnable(tap: k, enable: true) } }

    private func geldi(_ veri: Int, _ secenek: Bool) -> Bool {
        let kod = (veri >> 16) & 0xFFFF
        let hal = (veri >> 8) & 0xFF
        let tus: Tus
        switch kod {
        case 0: tus = .ac
        case 1: tus = .kis
        case 7: tus = .sustur
        default: return false
        }
        if hal == 0x0B { return tutulan.remove(kod) != nil }
        guard hal == 0x0A else { return false }
        // ⌥ ile basınca macOS ses ayarlarını açar, ona dokunulmaz.
        guard !secenek else { return false }
        // Susturma tuşu basılı tutulunca açılıp kapanmasın.
        if tus == .sustur, tutulan.contains(kod) { return true }
        guard bas?(tus) == true else { return false }
        tutulan.insert(kod)
        return true
    }
}
