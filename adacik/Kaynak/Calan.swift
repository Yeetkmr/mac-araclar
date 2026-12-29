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

/// Müzik ya da video çalan bir uygulama.
struct Oynatici: Identifiable, Equatable {
    let id: String
    var baslik: String
    var caliyor: Bool
}

struct OynaticiListesi: @unchecked Sendable {
    let liste: [[String: Any]]
    init?(_ satir: Data) {
        guard let l = (try? JSONSerialization.jsonObject(with: satir)) as? [[String: Any]] else { return nil }
        liste = l.map { $0.filter { !($0.value is NSNull) } }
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

    /// Birden fazlaysa adacıkta simgeleri çıkar.
    @Published private(set) var oynaticilar: [Oynatici] = []
    /// Kullanıcının seçtiği uygulama. Boşsa macOS'un öne çıkardığı gösterilir.
    @Published private(set) var secilen: String?
    private var oynaticiBilgi: [String: [String: Any]] = [:]
    private var oynaticiSureci: Process?
    private var izleniyor = false
    /// Son listede çalanlar. Yenisi eklenirse ve seçilen susmuşsa otomatiğe dönülür.
    private var calanlar: Set<String> = []
    private var kayip: Date?
    private var birakma: DispatchWorkItem?
    /// Komutlar sırayla gider, art arda basınca biri öbürünün hedefini bozmaz.
    private static let komutKuyrugu = DispatchQueue(label: "adacik.komut", qos: .userInteractive)

    /// macOS'un öne çıkardığı uygulamanın bilgisi.
    private var bilgi: [String: Any] = [:]
    /// Seçilen uygulama zaten öndeyse anlık gelen bilgi kullanılır, değilse listedeki.
    private var ekrandaki: [String: Any] { ondekiMi ? bilgi : secilen.flatMap { oynaticiBilgi[$0] } ?? bilgi }
    private static func kimlik(_ b: [String: Any]) -> String? {
        b["parentApplicationBundleIdentifier"] as? String ?? b["bundleIdentifier"] as? String
    }
    /// Gösterilen uygulama aynı zamanda macOS'un öne çıkardığı mı?
    var ondekiMi: Bool { secilen == nil || secilen == Self.kimlik(bilgi) }
    var gosterilen: String? { secilen ?? Self.kimlik(bilgi) }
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
        if ardArdaHata == 0 { komut(["release"]) }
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
            hata = "Couldn't read the song info"
        }
    }

    private func durdu(_ basladi: Date) {
        guard !kapaniyor else { return }
        bilgi = [:]
        guncelle()
        ardArdaHata = Date().timeIntervalSince(basladi) > 30 ? 0 : ardArdaHata + 1
        if ardArdaHata >= 4 {
            hata = "This macOS version doesn't share song info"
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.basla() }
        }
    }

    func kapat() {
        kapaniyor = true
        surec?.terminate()
        oynaticiSureci?.terminate()
    }

    // MARK: Birden fazla oynatıcı

    /// Liste yalnızca adacık açıkken ya da elle seçim yapılmışken izlenir, boşuna pil harcamaz.
    func acikDegisti(_ acik: Bool) {
        birakma?.cancel()
        if acik || secilen != nil {
            izleniyor = true
            oynaticiIzle()
            return
        }
        // Kısa süre sonra yeniden açılırsa liste hazır olsun diye hemen bırakılmaz.
        let i = DispatchWorkItem { [weak self] in
            guard let self, self.secilen == nil else { return }
            self.izleniyor = false
            self.oynaticiSureci?.terminate()
        }
        birakma = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: i)
    }

    func sec(_ id: String?) {
        guard secilen != id else { return }
        beklenenCalma = nil
        kayip = nil
        secilen = id
        guncelle()
    }

    private func oynaticiIzle() {
        guard oynaticiSureci == nil, !kapaniyor else { return }
        let p = Self.perl(["players"])
        let boru = Pipe()
        p.standardOutput = boru
        let okuyucu = SatirOkuyucu()
        boru.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            for satir in okuyucu.ekle(d) {
                guard let l = OynaticiListesi(satir) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.oynaticilarGeldi(l) } }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.oynaticiSureci = nil
                    if self.izleniyor { self.oynaticiIzle() }
                }
            }
        }
        do { try p.run(); oynaticiSureci = p } catch {}
    }

    private func oynaticilarGeldi(_ l: OynaticiListesi) {
        var b: [String: [String: Any]] = [:]
        for o in l.liste {
            guard let id = Self.kimlik(o) else { continue }
            // Aynı uygulamanın birden fazla sekmesi varsa çalanı göster.
            if b[id] != nil, o["playing"] as? Bool != true { continue }
            b[id] = o
        }
        // Şarkı değişirken uygulama bir an listeden düşebilir, seçim hemen bozulmaz.
        if let s = secilen, b[s] == nil {
            let k = kayip ?? Date()
            kayip = k
            if Date().timeIntervalSince(k) < 4 {
                b[s] = oynaticiBilgi[s]
                // Liste değişmezse yeni satır gelmez, sonucu bir kez daha sor.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.kayip == k else { return }
                        self.oynaticilarGeldi(l)
                    }
                }
            }
        } else {
            kayip = nil
        }
        oynaticiBilgi = b
        let simdiki = Set(b.filter { $0.value["playing"] as? Bool == true }.keys)
        let yeniBaslayan = simdiki.subtracting(calanlar)
        calanlar = simdiki
        let y = b.map { Oynatici(id: $0.key, baslik: $0.value["title"] as? String ?? "", caliyor: $0.value["playing"] as? Bool ?? false) }
            .sorted { $0.id < $1.id }
        if y != oynaticilar { oynaticilar = y }
        if let s = secilen {
            if b[s] == nil || (!simdiki.contains(s) && !yeniBaslayan.isEmpty) { secilen = nil; kayip = nil }
            guncelle()
        }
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

    private func guncelle() {
        let bilgi = ekrandaki
        func sayi(_ k: String) -> Double? { (bilgi[k] as? NSNumber)?.doubleValue }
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
        Self.komutKuyrugu.async {
            do { try p.run() } catch { return }
            p.waitUntilExit()
        }
    }

    /// Öndeki olmayan bir uygulamaya komut. Sonuç, sorun olursa bakılabilsin diye kayda düşer.
    private func hedefeGonder(_ no: Int, _ konum: Int = 0) {
        guard let s = secilen else { return }
        let istemci = oynaticiBilgi[s]?["bundleIdentifier"] as? String ?? s
        let p = Self.perl(["sendto", String(no), s, istemci, String(konum)])
        let boru = Pipe()
        p.standardOutput = boru
        p.qualityOfService = .userInteractive
        Self.komutKuyrugu.async {
            do { try p.run() } catch { return }
            let d = boru.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let sonuc = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            Self.kaydet("\(Date()) \(no) \(s) \(istemci) \(sonuc) \(p.terminationStatus)\n")
        }
    }

    nonisolated private static func kaydet(_ s: String) {
        let g = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/mac-araclar", isDirectory: true)
        try? FileManager.default.createDirectory(at: g, withIntermediateDirectories: true)
        let y = g.appendingPathComponent("medya.txt")
        let eski = (try? String(contentsOf: y, encoding: .utf8)) ?? ""
        try? (String(eski.suffix(4000)) + s).write(to: y, atomically: true, encoding: .utf8)
    }

    private func gonder(_ no: Int) {
        if ondekiMi { komut(["send", String(no), "--force"]) } else { hedefeGonder(no) }
    }

    func calDuraklat() {
        guard var p = parca else { return }
        let simdi = Date()
        p.konum = p.gecen(simdi)
        p.an = simdi
        p.caliyor.toggle()
        beklenenCalma = (p.caliyor, simdi.addingTimeInterval(ondekiMi ? 1.5 : 3))
        parca = p
        // Başka uygulamaya aç-kapa yerine açıkça çal (0) ya da dur (1) denir.
        gonder(ondekiMi ? 2 : p.caliyor ? 0 : 1)
    }

    func sonraki() { gonder(4) }
    func onceki() { gonder(5) }

    func sar(_ saniye: Double) {
        guard var p = parca else { return }
        p.konum = saniye
        p.an = Date()
        parca = p
        let k = Int(max(0, saniye) * 1_000_000)
        if ondekiMi { komut(["seek", String(k)]) } else { hedefeGonder(-1, k) }
    }

    func uygulamayiAc() {
        guard let id = parca?.uygulama,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
