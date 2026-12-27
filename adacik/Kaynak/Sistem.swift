import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps
import SwiftUI

/// Küçük adacıkta kısa süre görünen bilgi: ses, şarj, mola, maç hatırlatması.
struct Bilgi: Equatable {
    var simge: String
    var yazi: String
    /// Doluysa yazının yanında çubuk çizilir.
    var oran: Double?
    /// Tam ekran uygulamalarda da gösterilsin mi?
    var tamEkran = false
}

struct BilgiGorunumu: View {
    let b: Bilgi
    @ObservedObject var durum: Durum

    var body: some View {
        let renk = Color(nsColor: durum.palet[.cizgi])
        HStack(spacing: 9) {
            Image(systemName: b.simge).foregroundStyle(renk).frame(width: 18)
            if let o = b.oran {
                GeometryReader { alan in
                    ZStack(alignment: .leading) {
                        Capsule().fill(renk.opacity(0.24))
                        Capsule().fill(renk).frame(width: max(5, alan.size.width * CGFloat(min(1, max(0, o)))))
                            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: o)
                    }
                    .frame(height: 5)
                    .frame(maxHeight: .infinity)
                }
            }
            Text(b.yazi).lineLimit(1).monospacedDigit().foregroundStyle(Color(nsColor: durum.palet[.baslik]))
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 14)
    }
}

/// Ses düzeyini ve şarj durumunu dinler. Sormaz, macOS haber verince çalışır.
@MainActor
final class Sistem {
    var goster: ((Bilgi) -> Void)?

    private var aygit = AudioDeviceID(0)
    private var sesDinleyici: AudioObjectPropertyListenerBlock?
    private var sonSes: (duzey: Double, kisik: Bool)?
    private var prizde: Bool?
    private var pilKaynagi: CFRunLoopSource?

    private static func adres(_ s: AudioObjectPropertySelector, _ k: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: k, mElement: kAudioObjectPropertyElementMain)
    }

    private static var aygitAdresi: AudioObjectPropertyAddress {
        adres(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    }
    private static var duzeyAdresi: AudioObjectPropertyAddress {
        adres(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }
    private static var kisikAdresi: AudioObjectPropertyAddress {
        adres(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    }

    func basla() {
        var a = Self.aygitAdresi
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.aygitBagla() }
        }
        aygitBagla()

        pilBak(ilk: true)
        let ben = Unmanaged.passUnretained(self).toOpaque()
        if let k = IOPSNotificationCreateRunLoopSource({ p in
            guard let p else { return }
            let s = Unmanaged<Sistem>.fromOpaque(p).takeUnretainedValue()
            MainActor.assumeIsolated { s.pilBak(ilk: false) }
        }, ben)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), k, .defaultMode)
            pilKaynagi = k
        }
    }

    // MARK: Ses

    /// Kulaklık takılınca ses aygıtı değişir, dinleyici yenisine taşınır.
    private func aygitBagla() {
        var d = Self.duzeyAdresi, k = Self.kisikAdresi
        if let s = sesDinleyici, aygit != 0 {
            AudioObjectRemovePropertyListenerBlock(aygit, &d, .main, s)
            AudioObjectRemovePropertyListenerBlock(aygit, &k, .main, s)
        }
        var a = Self.aygitAdresi
        var yeni = AudioDeviceID(0)
        var boy = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &boy, &yeni) == noErr, yeni != 0 else {
            aygit = 0
            return
        }
        aygit = yeni
        let s: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.sesBak() } }
        sesDinleyici = s
        AudioObjectAddPropertyListenerBlock(yeni, &d, .main, s)
        AudioObjectAddPropertyListenerBlock(yeni, &k, .main, s)
        sonSes = sesOku()
    }

    private func sesOku() -> (duzey: Double, kisik: Bool)? {
        var d = Self.duzeyAdresi, k = Self.kisikAdresi
        var duzey = Float32(0), kisik = UInt32(0)
        var boy = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(aygit, &d, 0, nil, &boy, &duzey) == noErr else { return nil }
        boy = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(aygit, &k, 0, nil, &boy, &kisik)
        return (Double(duzey), kisik != 0)
    }

    private func sesBak() {
        guard let s = sesOku() else { return }
        if let o = sonSes, abs(o.duzey - s.duzey) < 0.004, o.kisik == s.kisik { return }
        sonSes = s
        let sessiz = s.kisik || s.duzey < 0.004
        let simge = sessiz ? "speaker.slash.fill" : s.duzey < 0.34 ? "speaker.wave.1.fill" : s.duzey < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        goster?(Bilgi(simge: simge, yazi: sessiz ? "Muted" : "\(Int((s.duzey * 100).rounded()))%", oran: sessiz ? 0 : s.duzey))
    }

    // MARK: Şarj

    private func pilBak(ilk: Bool) {
        guard let bilgi = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let liste = IOPSCopyPowerSourcesList(bilgi)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for k in liste {
            guard let a = IOPSGetPowerSourceDescription(bilgi, k)?.takeUnretainedValue() as? [String: Any],
                  a["Type"] as? String == "InternalBattery",
                  let n = a["Current Capacity"] as? Int else { continue }
            let p = a["Power Source State"] as? String == "AC Power"
            let once = prizde
            prizde = p
            if ilk || once == p { return }
            let s = p ? "battery.100percent.bolt" : n > 60 ? "battery.75percent" : n > 25 ? "battery.50percent" : "battery.25percent"
            goster?(Bilgi(simge: s, yazi: p ? "Charging, \(n)%" : "On battery, \(n)%", oran: Double(n) / 100, tamEkran: true))
            return
        }
    }
}
