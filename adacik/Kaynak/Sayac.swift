import AppKit
import SwiftUI

/// Çalışma ve mola sayacı. Bitiş anına göre sayar, yani uygulama gecikse de süre kaymaz.
@MainActor
final class Sayac: ObservableObject {
    enum Evre { case kapali, calisma, mola }

    @Published private(set) var evre = Evre.kapali
    @Published private(set) var duraklatildi = false
    @Published private(set) var kalan: Double = 0
    /// Bugün çalışılan saniye.
    @Published private(set) var bugun: Double = 0
    @Published var calismaDk: Int { didSet { UserDefaults.standard.set(calismaDk, forKey: "calismaDk") } }
    @Published var hedefAd: String { didSet { UserDefaults.standard.set(hedefAd, forKey: "hedefAd") } }
    @Published var hedefTarih: Date { didSet { UserDefaults.standard.set(Self.gun(hedefTarih), forKey: "hedefTarih") } }
    @Published var sesli: Bool { didSet { UserDefaults.standard.set(sesli, forKey: "sayacSesi") } }
    /// Çalışma ya da mola kendiliğinden bitince.
    var bitti: ((Evre) -> Void)?

    static let secenekler = [25, 50, 90]
    private var bitis = Date()
    private var sonTik = Date()
    private var gunu = Sayac.gun(Date())
    private var zamanlayici: Timer?

    init() {
        let u = UserDefaults.standard
        let dk = u.integer(forKey: "calismaDk")
        calismaDk = Self.secenekler.contains(dk) ? dk : 25
        hedefAd = u.string(forKey: "hedefAd") ?? ""
        hedefTarih = Self.tarih(u.string(forKey: "hedefTarih") ?? "") ?? Date()
        sesli = u.bool(forKey: "sayacSesi")
        bugun = u.double(forKey: "calisma." + gunu)
    }

    var molaDk: Int { calismaDk >= 90 ? 15 : calismaDk >= 50 ? 10 : 5 }
    private var toplam: Double { Double(evre == .mola ? molaDk : calismaDk) * 60 }
    var oran: Double { evre == .kapali ? 0 : min(1, max(0, 1 - kalan / toplam)) }

    static func gun(_ d: Date) -> String {
        let b = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", b.year ?? 0, b.month ?? 0, b.day ?? 0)
    }

    private static func tarih(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    var hedefYazisi: String? {
        guard !hedefAd.isEmpty else { return nil }
        let t = Calendar.current
        let n = t.dateComponents([.day], from: t.startOfDay(for: Date()), to: t.startOfDay(for: hedefTarih)).day ?? -1
        if n < 0 { return nil }
        return n == 0 ? "\(hedefAd) is today" : "\(hedefAd): \(n) day\(n == 1 ? "" : "s")"
    }

    var bugunYazisi: String {
        let dk = Int(bugun / 60)
        return dk >= 60 ? "Today \(dk / 60)h \(dk % 60)m" : "Today \(dk)m"
    }

    var kalanYazisi: String {
        let s = Int(kalan.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Denetim

    /// Kapalıysa başlatır, sayıyorsa duraklatır, duruyorsa sürdürür.
    func bas() {
        if evre == .kapali { gec(.calisma) } else if duraklatildi { surdur() } else { duraklat() }
    }

    func dur() {
        kaydet()
        zamanlayici?.invalidate()
        zamanlayici = nil
        evre = .kapali
        duraklatildi = false
        kalan = 0
    }

    private func gec(_ e: Evre) {
        evre = e
        duraklatildi = false
        kalan = toplam
        bitis = Date().addingTimeInterval(toplam)
        sonTik = Date()
        guard zamanlayici == nil else { return }
        let z = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tik() } }
        z.tolerance = 0.1
        RunLoop.main.add(z, forMode: .common)
        zamanlayici = z
    }

    private func duraklat() {
        duraklatildi = true
        kaydet()
    }

    private func surdur() {
        duraklatildi = false
        bitis = Date().addingTimeInterval(kalan)
        sonTik = Date()
    }

    private func tik() {
        guard evre != .kapali, !duraklatildi else { return }
        let simdi = Date()
        let gecen = simdi.timeIntervalSince(sonTik)
        // Mac uyuduysa o süre çalışma sayılmaz, sayaç kaldığı yerde bekler.
        if gecen > 30 || gecen < 0 { duraklat(); return }
        sonTik = simdi
        if evre == .calisma {
            gunDenetle(simdi)
            bugun += gecen
            if Int(bugun) % 15 == 0 { kaydet() }
        }
        kalan = max(0, bitis.timeIntervalSince(simdi))
        guard kalan <= 0 else { return }
        let biten = evre
        kaydet()
        if biten == .calisma { gec(.mola) } else { dur() }
        if sesli { NSSound(named: "Glass")?.play() }
        bitti?(biten)
    }

    func gunDenetle(_ d: Date = Date()) {
        let g = Self.gun(d)
        guard g != gunu else { return }
        kaydet()
        gunu = g
        bugun = UserDefaults.standard.double(forKey: "calisma." + g)
    }

    func kaydet() { UserDefaults.standard.set(bugun, forKey: "calisma." + gunu) }
}

// MARK: Görünüm

/// Adacığın sol üstünden alt kenarı dolanıp sağ üstüne çıkan çizgi.
struct KenarSekli: Shape {
    var kose: CGFloat

    var animatableData: CGFloat {
        get { kose }
        set { kose = newValue }
    }

    func path(in r: CGRect) -> Path {
        let k = r.insetBy(dx: 1, dy: 0)
        let alt = r.maxY - 1
        let c = min(kose, k.width / 2, max(0, alt - r.minY))
        var p = Path()
        p.move(to: CGPoint(x: k.minX, y: r.minY))
        p.addLine(to: CGPoint(x: k.minX, y: alt - c))
        p.addQuadCurve(to: CGPoint(x: k.minX + c, y: alt), control: CGPoint(x: k.minX, y: alt))
        p.addLine(to: CGPoint(x: k.maxX - c, y: alt))
        p.addQuadCurve(to: CGPoint(x: k.maxX, y: alt - c), control: CGPoint(x: k.maxX, y: alt))
        p.addLine(to: CGPoint(x: k.maxX, y: r.minY))
        return p
    }
}

/// Süre ilerledikçe kenarı dolanan ince halka ve süre bitince gelen parıltı.
struct KenarHalkasi: View {
    @ObservedObject var sayac: Sayac
    @ObservedObject var durum: Durum
    let kose: CGFloat

    var body: some View {
        let renk = Color(nsColor: durum.palet[.cizgi])
        ZStack {
            if sayac.evre != .kapali {
                KenarSekli(kose: kose).stroke(renk.opacity(0.22), lineWidth: 2)
                KenarSekli(kose: kose)
                    .trim(from: 0, to: sayac.oran)
                    .stroke(renk.opacity(sayac.duraklatildi ? 0.45 : 1), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .animation(.linear(duration: 1), value: sayac.oran)
            }
            KenarSekli(kose: kose).stroke(renk, lineWidth: 8).blur(radius: 5).opacity(durum.parla ? 1 : 0)
        }
        .allowsHitTesting(false)
    }
}

/// Müzik yokken küçük adacıkta görünen süre.
struct SayacOzeti: View {
    @ObservedObject var sayac: Sayac
    @ObservedObject var durum: Durum

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: sayac.evre == .mola ? "cup.and.saucer.fill" : "book.fill")
                .foregroundStyle(Color(nsColor: durum.palet[.cizgi]))
            Text(sayac.duraklatildi ? "\(sayac.kalanYazisi), paused" : sayac.kalanYazisi)
                .monospacedDigit()
                .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
        }
        .font(.system(size: 12, weight: .semibold))
    }
}

/// Açık adacıktaki sayaç satırı.
struct SayacSatiri: View {
    @ObservedObject var sayac: Sayac
    @ObservedObject var durum: Durum

    var body: some View {
        let renk = Color(nsColor: durum.palet[.dugme])
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ustYazi)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                Text([sayac.bugunYazisi, sayac.hedefYazisi].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            dugme(sayac.evre == .kapali || sayac.duraklatildi ? "play.fill" : "pause.fill", "Start or pause the timer") { sayac.bas() }
            if sayac.evre != .kapali { dugme("stop.fill", "Stop the timer") { sayac.dur() } }
            if !durum.muzikVar { dugme("gearshape.fill", "Settings") { durum.ayarAc?() } }
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(renk.opacity(0.10)))
    }

    private var ustYazi: String {
        switch sayac.evre {
        case .kapali: return "Focus, \(sayac.calismaDk) min"
        case .calisma: return "Focus \(sayac.kalanYazisi)"
        case .mola: return "Break \(sayac.kalanYazisi)"
        }
    }

    private func dugme(_ s: String, _ ad: String, _ islem: @escaping () -> Void) -> some View {
        Button(action: islem) {
            Image(systemName: s).font(.system(size: 14)).foregroundStyle(Color(nsColor: durum.palet[.dugme]))
        }
        .buttonStyle(BasmaStili(isik: Color(nsColor: durum.palet[.dugme]), en: 32, boy: 32))
        .accessibilityLabel(ad)
    }
}

/// Hiçbir şey yokken çağrılan küçük adacık: bugünkü çalışma süresi.
struct CagriOzeti: View {
    @ObservedObject var sayac: Sayac
    @ObservedObject var durum: Durum

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "book.fill").foregroundStyle(Color(nsColor: durum.palet[.cizgi]))
            Text(sayac.bugunYazisi).monospacedDigit().foregroundStyle(Color(nsColor: durum.palet[.baslik]))
        }
        .font(.system(size: 12, weight: .semibold))
    }
}
