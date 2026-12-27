import AppKit
import SwiftUI

struct Parca: Equatable {
    var baslik = ""
    var sanatci = ""
    var sure: Double = 0
    var konum: Double = 0
    var an = Date()
    var hiz: Double = 1
    var caliyor = false
    var uygulama: String?

    func gecen(_ simdi: Date) -> Double {
        let g = caliyor ? konum + simdi.timeIntervalSince(an) * hiz : konum
        return sure > 0 ? min(max(0, g), sure) : max(0, g)
    }
}

/// Arka planda çözülmüş tek bir güncelleme.
struct Guncelleme: @unchecked Sendable {
    let fark: Bool
    let yuk: [String: Any]

    init?(_ satir: Data) {
        guard let j = (try? JSONSerialization.jsonObject(with: satir)) as? [String: Any],
              let y = j["payload"] as? [String: Any] else { return nil }
        fark = (j["diff"] as? Bool) ?? false
        yuk = y
    }
}

/// Borudan gelen parçalı baytları satırlara ayırır. Yalnızca okuma kuyruğunda kullanılır.
final class SatirOkuyucu: @unchecked Sendable {
    private var kalan = Data()
    func ekle(_ d: Data) -> [Data] {
        kalan.append(d)
        guard d.contains(10) else { return [] }
        var p = kalan.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
        kalan = p.removeLast()
        return p.filter { !$0.isEmpty }
    }
}

/// Çalan şarkıyı dinler ve oynatıcıya komut gönderir.
@MainActor
final class Calan: ObservableObject {
    @Published private(set) var parca: Parca?
    @Published private(set) var kapak: CGImage?
    @Published private(set) var kapakRengi: NSColor?
    /// Her yeni kapakta artar, geçiş animasyonunu tetikler.
    @Published private(set) var kapakNo = 0
    @Published private(set) var hata: String?

    private var bilgi: [String: Any] = [:]
    private var surec: Process?
    private var kapakIz: Int?
    private var ardArdaHata = 0
    private var kapaniyor = false
    /// Düğmeye basınca ekran hemen değişir. Oynatıcının eski durumu bu süre içinde gelirse yok sayılır.
    private var beklenenCalma: (deger: Bool, bitis: Date)?

    private static let betik = Bundle.main.resourceURL!.appendingPathComponent("mediaremote-adapter.pl").path
    private static let cerceve = Bundle.main.bundleURL
        .appendingPathComponent("Contents/Frameworks/MediaRemoteAdapter.framework").path

    private static func perl(_ arg: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [betik, cerceve] + arg
        p.standardError = FileHandle.nullDevice
        return p
    }

    // MARK: Dinleme

    func basla() {
        let p = Self.perl(["stream", "--micros", "--debounce=40"])
        let boru = Pipe()
        p.standardOutput = boru
        let okuyucu = SatirOkuyucu()
        let basladi = Date()
        boru.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            for satir in okuyucu.ekle(d) {
                guard let g = Guncelleme(satir) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.isle(g) } }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.durdu(basladi) } }
        }
        do {
            try p.run()
            surec = p
        } catch {
            hata = "Şarkı bilgisi okunamadı"
        }
    }

    private func durdu(_ basladi: Date) {
        guard !kapaniyor else { return }
        bilgi = [:]
        guncelle()
        ardArdaHata = Date().timeIntervalSince(basladi) > 30 ? 0 : ardArdaHata + 1
        if ardArdaHata >= 4 {
            hata = "Bu macOS sürümü şarkı bilgisini vermiyor"
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.basla() }
        }
    }

    func kapat() {
        kapaniyor = true
        surec?.terminate()
    }

    private func isle(_ g: Guncelleme) {
        if hata != nil { hata = nil }
        if g.fark {
            for (k, v) in g.yuk {
                if v is NSNull { bilgi[k] = nil } else { bilgi[k] = v }
            }
        } else {
            bilgi = g.yuk.filter { !($0.value is NSNull) }
        }
        guncelle()
    }

    private func sayi(_ k: String) -> Double? { (bilgi[k] as? NSNumber)?.doubleValue }

    private func guncelle() {
        guard let baslik = bilgi["title"] as? String, !baslik.isEmpty else {
            if parca != nil { parca = nil }
            kapakAyarla(nil)
            return
        }
        var p = Parca()
        p.baslik = baslik
        p.sanatci = bilgi["artist"] as? String ?? ""
        p.sure = (sayi("durationMicros") ?? 0) / 1_000_000
        p.konum = (sayi("elapsedTimeMicros") ?? 0) / 1_000_000
        if let t = sayi("timestampEpochMicros") { p.an = Date(timeIntervalSince1970: t / 1_000_000) }
        p.caliyor = (bilgi["playing"] as? NSNumber)?.boolValue ?? false
        let hiz = sayi("playbackRate") ?? 1
        p.hiz = hiz > 0 ? hiz : 1
        p.uygulama = bilgi["parentApplicationBundleIdentifier"] as? String ?? bilgi["bundleIdentifier"] as? String

        if let b = beklenenCalma {
            if b.bitis < Date() || b.deger == p.caliyor {
                beklenenCalma = nil
            } else if let eski = parca, eski.baslik == p.baslik {
                return
            }
        }
        if p != parca { parca = p }
        kapakAyarla(bilgi["artworkData"] as? String)
    }

    private func kapakAyarla(_ s: String?) {
        guard let s, !s.isEmpty else {
            kapakIz = nil
            if kapak != nil { kapak = nil }
            if kapakRengi != nil { kapakRengi = nil }
            return
        }
        let iz = s.hashValue
        guard iz != kapakIz else { return }
        kapakIz = iz
        // Çözme işi arka planda, ana akış yalnızca küçük hazır resmi alır.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let resim = Data(base64Encoded: s, options: .ignoreUnknownCharacters).flatMap { Resim.kucult($0, 144) }
            let renk = resim.flatMap { Resim.baskinRenk($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.kapakIz == iz else { return }
                    self.kapakNo += 1
                    self.kapak = resim
                    self.kapakRengi = renk
                }
            }
        }
    }

    // MARK: Komutlar

    private func komut(_ arg: [String]) {
        let p = Self.perl(arg)
        p.standardOutput = FileHandle.nullDevice
        p.qualityOfService = .userInteractive
        try? p.run()
    }

    func calDuraklat() {
        guard var p = parca else { return }
        let simdi = Date()
        p.konum = p.gecen(simdi)
        p.an = simdi
        p.caliyor.toggle()
        beklenenCalma = (p.caliyor, simdi.addingTimeInterval(1.5))
        parca = p
        komut(["send", "2", "--force"])
    }

    func sonraki() { komut(["send", "4", "--force"]) }
    func onceki() { komut(["send", "5", "--force"]) }

    func sar(_ saniye: Double) {
        guard var p = parca else { return }
        p.konum = saniye
        p.an = Date()
        parca = p
        komut(["seek", String(Int(max(0, saniye) * 1_000_000))])
    }

    func uygulamayiAc() {
        guard let id = parca?.uygulama,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
