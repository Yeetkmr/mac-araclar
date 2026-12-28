import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps
import SwiftUI

/// O anki ses. Yüzde hep beşin katıdır.
struct SesHali: Equatable {
    var yuzde: Int
    var sessiz: Bool
    /// HDMI gibi çıkışlarda ses buradan değiştirilemez.
    var ayarlanir: Bool

    var simge: String {
        sessiz ? "speaker.slash.fill" : yuzde < 35 ? "speaker.wave.1.fill" : yuzde < 70 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

/// Açık adacıktaki ses satırı. Yalnızca gösterir, ayar klavyeden yapılır.
struct SesSatiri: View {
    @ObservedObject var durum: Durum

    var body: some View {
        let renk = Color(nsColor: durum.palet[.sure])
        let s = durum.ses
        HStack(spacing: 10) {
            Image(systemName: s.simge)
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: durum.palet[.dugme]))
                .frame(width: 20)
            GeometryReader { alan in
                ZStack(alignment: .leading) {
                    Capsule().fill(renk.opacity(0.24))
                    Capsule().fill(renk)
                        .frame(width: max(4, alan.size.width * CGFloat(s.sessiz ? 0 : s.yuzde) / 100))
                        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: s)
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
            }
            Text(s.sessiz ? "Muted" : "\(s.yuzde)%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
                .frame(width: 40, alignment: .trailing)
        }
        .opacity(s.ayarlanir ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.sessiz ? "Volume, muted" : "Volume, \(s.yuzde)%")
    }
}

/// Küçük adacıkta kısa süre görünen bilgi: ses, şarj, mola, maç hatırlatması.
struct Bilgi: Equatable {
    var simge: String
    var yazi: String
    /// Doluysa yazının yanında çubuk çizilir.
    var oran: Double?
    /// Tam ekran uygulamalarda da gösterilsin mi?
    var tamEkran = false
    /// Ekranda kalacağı saniye.
    var sure = 1.6
    var sesMi = false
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
    let tuslar = SesTuslari()
    var sesDegisti: ((SesHali) -> Void)?
    /// Ses tuşlarını biz mi yönetelim?
    var tuslarBizde: () -> Bool = { false }
    /// Ekran gibi bazı çıkışların sesi buradan değiştirilemez, tuş o zaman macOS'a kalır.
    private var ayarlanir = false
    private var susmadanOnce: Double = 0.3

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
        tuslar.bas = { [weak self] t in self?.tusaBasildi(t) ?? false }
        tuslar.basla()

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
            ayarlanir = false
            sesBildir(nil)
            return
        }
        aygit = yeni
        ayarlanir = Self.degisirMi(yeni, &d)
        let s: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.sesBak() } }
        sesDinleyici = s
        AudioObjectAddPropertyListenerBlock(yeni, &d, .main, s)
        AudioObjectAddPropertyListenerBlock(yeni, &k, .main, s)
        sonSes = sesOku()
        sesBildir(sonSes)
    }

    private func sesBildir(_ s: (duzey: Double, kisik: Bool)?) {
        guard let s else { sesDegisti?(SesHali(yuzde: 0, sessiz: true, ayarlanir: false)); return }
        let sessiz = s.kisik || s.duzey < 0.004
        let y = Int((s.duzey * 20).rounded()) * 5
        sesDegisti?(SesHali(yuzde: sessiz ? y : max(5, y), sessiz: sessiz, ayarlanir: ayarlanir))
    }

    private func sustur(_ s: (duzey: Double, kisik: Bool)) -> Bool {
        if kisikYaz(!s.kisik) { return true }
        // Susturma düğmesi olmayan aygıtta ses sıfırlanır, yeniden basınca geri gelir.
        guard s.duzey > 0.004 else { return duzeyYaz(susmadanOnce) }
        susmadanOnce = s.duzey
        return duzeyYaz(0)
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

    private static func degisirMi(_ a: AudioDeviceID, _ ad: inout AudioObjectPropertyAddress) -> Bool {
        var b = DarwinBoolean(false)
        return AudioObjectHasProperty(a, &ad) && AudioObjectIsPropertySettable(a, &ad, &b) == noErr && b.boolValue
    }

    /// Ses hep beşin katlarında gezer: %31'deyken aç %35, kıs %30 yapar.
    private func tusaBasildi(_ t: SesTuslari.Tus) -> Bool {
        guard tuslarBizde(), ayarlanir, let s = sesOku() else { return false }
        switch t {
        case .ac, .kis:
            let n = s.duzey * 20
            let yakin = n.rounded()
            // Aygıtlar değeri küsuratlı geri verebilir, çok yakınsa o basamakta sayılır.
            let oturmus = abs(n - yakin) < 0.2
            let hedef = t == .ac ? (oturmus ? yakin + 1 : n.rounded(.up)) : (oturmus ? yakin - 1 : n.rounded(.down))
            guard duzeyYaz(min(20, max(0, hedef)) / 20) else { return false }
            if s.kisik { _ = kisikYaz(false) }
        case .sustur:
            guard sustur(s) else { return false }
        }
        // En sonda ya da en başta değer değişmese de gösterge çıksın.
        if let y = sesOku() {
            sonSes = y
            sesGoster(y)
        }
        return true
    }

    private func duzeyYaz(_ v: Double) -> Bool {
        var d = Self.duzeyAdresi
        var y = Float32(v)
        return AudioObjectSetPropertyData(aygit, &d, 0, nil, UInt32(MemoryLayout<Float32>.size), &y) == noErr
    }

    private func kisikYaz(_ k: Bool) -> Bool {
        var a = Self.kisikAdresi
        guard Self.degisirMi(aygit, &a) else { return false }
        var y: UInt32 = k ? 1 : 0
        return AudioObjectSetPropertyData(aygit, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &y) == noErr
    }

    private func sesBak() {
        guard let s = sesOku() else { return }
        if let o = sonSes, abs(o.duzey - s.duzey) < 0.004, o.kisik == s.kisik { return }
        sonSes = s
        sesGoster(s)
    }

    private func sesGoster(_ s: (duzey: Double, kisik: Bool)) {
        sesBildir(s)
        let sessiz = s.kisik || s.duzey < 0.004
        let simge = sessiz ? "speaker.slash.fill" : s.duzey < 0.34 ? "speaker.wave.1.fill" : s.duzey < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        // Yüzde hep 0 ya da 5 ile biter.
        let yuzde = max(5, Int((s.duzey * 20).rounded()) * 5)
        // macOS'un göstergesi gizliyken tam ekranda da bizimki görünmeli.
        goster?(Bilgi(simge: simge, yazi: sessiz ? "Muted" : "\(yuzde)%", oran: sessiz ? 0 : Double(yuzde) / 100, tamEkran: tuslarBizde(), sesMi: true))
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
            goster?(Bilgi(simge: s, yazi: p ? "Charging, \(n)%" : "On battery, \(n)%", oran: Double(n) / 100, tamEkran: true, sure: 2.8))
            return
        }
    }
}
