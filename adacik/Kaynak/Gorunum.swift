import AppKit
import SwiftUI

/// Adacığın o anki hâli ve ayarlar.
@MainActor
final class Durum: ObservableObject {
    @Published var acik = false
    @Published var gorunur = false
    @Published var surukle: Double?
    @Published var muzikVar = false
    @Published var rafDolu = false
    /// Ekranın üstüne doğru dosya sürükleniyor.
    @Published var surukleniyor = false
    /// Sürüklenen dosya tam rafın üstünde.
    @Published var hedef = false
    /// Sayaç çalışıyor ya da duraklatılmış.
    @Published var sayacVar = false
    @Published var kelimeVar = false
    /// Gösterecek bir şey yokken imleçle çağrıldı.
    @Published var cagrildi = false
    /// Kısa süreliğine görünen ses, şarj ve hatırlatma bilgisi.
    @Published var bilgi: Bilgi?
    /// Süre bitince kenarların parlaması.
    @Published var parla = false
    @Published var ses = SesHali(yuzde: 0, sessiz: false, ayarlanir: false)
    /// Ses az önce değişti: açık adacık aşağı doğru uzayıp çubuğu gösterir.
    @Published var sesGorunur = false
    /// Açık adacıkta da ses değişimi gösterilsin mi?
    @Published var sesAcik: Bool { didSet { UserDefaults.standard.set(sesAcik, forKey: "sesCubugu") } }
    @Published var sayacAcik: Bool { didSet { UserDefaults.standard.set(sayacAcik, forKey: "sayac") } }
    @Published var macosSesGizle: Bool { didSet { UserDefaults.standard.set(macosSesGizle, forKey: "macosSesGizle") } }
    /// Ses tuşlarını yakalama izni verildi ve çalışıyor.
    @Published var sesIzni = false
    @Published var sistemAcik: Bool { didSet { UserDefaults.standard.set(sistemAcik, forKey: "sistem") } }
    /// Yanlardaki skor bölümlerinin eni. Maç yokken sıfır, gol olunca dışa doğru uzar.
    @Published var solEn: CGFloat = 0
    @Published var sagEn: CGFloat = 0
    @Published var skorAcik: Bool { didSet { UserDefaults.standard.set(skorAcik, forKey: "skor") } }
    @Published var rafAcik: Bool { didSet { UserDefaults.standard.set(rafAcik, forKey: "raf") } }
    @Published var barBoyu: CGFloat = 24
    /// Ekranda görünen renkler.
    @Published var palet = Palet.uret(Palet.mor)
    /// Kullanıcının seçtiği renkler.
    @Published private(set) var secilen = Palet.uret(Palet.mor)
    @Published var kaynak: Kaynak { didSet { UserDefaults.standard.set(kaynak.rawValue, forKey: "kaynak"); degisti?() } }
    @Published var cam: Bool { didSet { UserDefaults.standard.set(cam, forKey: "cam") } }
    var degisti: (() -> Void)?
    var ayarAc: (() -> Void)?
    var kapat: (() -> Void)?

    init() {
        let u = UserDefaults.standard
        kaynak = Kaynak(rawValue: u.string(forKey: "kaynak") ?? "") ?? .sabit
        cam = u.bool(forKey: "cam")
        skorAcik = u.object(forKey: "skor") as? Bool ?? true
        rafAcik = u.object(forKey: "raf") as? Bool ?? true
        sesAcik = u.object(forKey: "sesCubugu") as? Bool ?? true
        sayacAcik = u.object(forKey: "sayac") as? Bool ?? true
        macosSesGizle = u.object(forKey: "macosSesGizle") as? Bool ?? true
        sistemAcik = u.object(forKey: "sistem") as? Bool ?? true
        for o in Oge.allCases {
            if let c = NSColor.onaltilik(u.string(forKey: "renk." + o.rawValue) ?? "") { secilen[o] = c }
        }
        palet = secilen
    }

    func sec(_ o: Oge, _ c: NSColor) {
        secilen[o] = c
        UserDefaults.standard.set(c.onaltilik, forKey: "renk." + o.rawValue)
        degisti?()
    }

    /// Arka plan dışındaki her şeyi bu rengin tonlarına çevirir.
    func hepsiniBoya(_ c: NSColor) {
        secilen = Palet.uret(c, zemin: secilen[.zemin])
        for o in Oge.allCases { UserDefaults.standard.set(secilen[o].onaltilik, forKey: "renk." + o.rawValue) }
        if kaynak == .sabit { degisti?() } else { kaynak = .sabit }
    }

    static let pencere = CGSize(width: 700, height: 470)
    static let acikEn: CGFloat = 350
    static let kapaliEn: CGFloat = 210
    var rafGorunur: Bool { rafDolu || surukleniyor }
    /// Açık adacıkta satırlar alt alta dizilir: müzik, sayaç, kelime, raf, ses.
    var sayacUst: CGFloat { barBoyu + (muzikVar ? 118 : 4) }
    var kelimeUst: CGFloat { sayacUst + (sayacAcik ? 56 : 0) }
    var rafUst: CGFloat { kelimeUst + (kelimeVar ? 66 : 0) }
    /// Ses satırı en altta, öbür satırların yerini oynatmadan açılır.
    var sesUst: CGFloat { rafUst + (rafGorunur ? 90 : 4) }
    var acikBoy: CGFloat { sesUst + (sesGorunur ? 36 : 0) }
    /// Küçük hâlde ortadaki bölümün eni.
    var ortaEn: CGFloat { bilgi == nil ? Self.kapaliEn : 270 }
    var skorVar: Bool { solEn > 0 || sagEn > 0 }
    /// İki yanda da maç varsa ortası boş kalsa bile çizilir.
    private var ortaYer: CGFloat { ortaVar || (solEn > 0 && sagEn > 0) ? ortaEn : 0 }
    var boyut: CGSize {
        if !gorunur { return CGSize(width: 130, height: 0) }
        if acik { return CGSize(width: Self.acikEn, height: acikBoy) }
        return CGSize(width: ortaYer + solEn + sagEn, height: barBoyu)
    }
    var ortaVar: Bool { muzikVar || rafGorunur || sayacVar || kelimeVar || cagrildi || bilgi != nil }
    /// Skor yanlara eklenir: ortadaki bölüm yerinden oynamasın diye şekil bu kadar kayar.
    var kayma: CGFloat {
        if acik || !gorunur { return 0 }
        if ortaYer > 0 { return (sagEn - solEn) / 2 }
        return solEn > 0 ? -(ortaEn + solEn) / 2 : (ortaEn + sagEn) / 2
    }

    // Yaylar yarıda kesilince kaldığı hızdan devam eder, bu yüzden hızlı girip çıkınca sıçramaz.
    static let acilma = Animation.spring(response: 0.36, dampingFraction: 0.78)
    static let kapanma = Animation.spring(response: 0.30, dampingFraction: 0.95)
}

// MARK: Ses çizgileri

/// SwiftUI'nin kendi çizimi: adacıkla aynı karede hareket ettiği için kayma olmaz.
struct CizgiSekli: Shape {
    var zaman: Double
    /// 0 duruyor, 1 çalıyor. Durunca çizgiler yumuşakça iner.
    var canlilik: Double

    var animatableData: Double {
        get { canlilik }
        set { canlilik = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let hiz: [Double] = [7.1, 9.3, 6.2, 8.4]
        let faz: [Double] = [0, 1.7, 3.9, 5.2]
        let en = r.width * 0.16
        let ara = (r.width - en * 4) / 3
        for i in 0..<4 {
            let a = sin(zaman * hiz[i] + faz[i])
            let b = sin(zaman * hiz[i] * 0.53 + faz[i] * 2.1)
            let seviye = 0.56 + 0.26 * a + 0.18 * b
            let oran = 0.2 + (max(0.2, seviye) - 0.2) * canlilik
            let boy = r.height * CGFloat(oran)
            let k = CGRect(x: r.minX + CGFloat(i) * (en + ara), y: r.midY - boy / 2, width: en, height: boy)
            p.addRoundedRect(in: k, cornerSize: CGSize(width: en / 2, height: en / 2))
        }
        return p
    }
}

struct Cizgiler: View {
    let caliyor: Bool
    let renk: Color
    @Environment(\.accessibilityReduceMotion) private var sakin

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !caliyor || sakin)) { t in
            CizgiSekli(zaman: t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000),
                       canlilik: caliyor ? 1 : 0)
                .fill(renk)
        }
        .animation(.easeOut(duration: 0.22), value: caliyor)
    }
}

struct Cam: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Basıldığı anda küçülür, yani tepki tıklama bitmeden görünür.
struct BasmaStili: ButtonStyle {
    let isik: Color
    var en: CGFloat = 44
    var boy: CGFloat = 34
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: en, height: boy)
            .background(Circle().fill(isik.opacity(configuration.isPressed ? 0.22 : 0)))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.84 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.05) : .spring(response: 0.3, dampingFraction: 0.5),
                       value: configuration.isPressed)
    }
}

// MARK: Süre çubuğu

struct SureCubugu: View {
    let parca: Parca
    @ObservedObject var durum: Durum
    let sar: (Double) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: parca.caliyor && durum.acik ? 0.25 : 60)) { t in
            let g = durum.surukle ?? parca.gecen(t.date)
            HStack(spacing: 8) {
                Text(yaz(g)).frame(width: 40, alignment: .leading)
                GeometryReader { alan in
                    let oran = parca.sure > 0 ? min(1, g / parca.sure) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(nsColor: durum.palet[.sure]).opacity(0.24))
                        Capsule().fill(Color(nsColor: durum.palet[.sure]))
                            .frame(width: max(4, alan.size.width * oran))
                            // Konum adacığın yayına karışmasın: ilerleme hiç animasyonlanmaz, küçük adımlarla ilerler.
                            .transaction { $0.animation = nil }
                    }
                    .frame(height: durum.surukle == nil ? 4 : 8)
                    .frame(maxHeight: .infinity)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: durum.surukle == nil)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { d in durum.surukle = yer(d.location.x, alan.size.width) }
                            .onEnded { d in
                                sar(yer(d.location.x, alan.size.width))
                                durum.surukle = nil
                            }
                    )
                }
                Text(yaz(parca.sure)).frame(width: 40, alignment: .trailing)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
        }
        .frame(height: 16)
    }

    private func yer(_ x: CGFloat, _ en: CGFloat) -> Double {
        Double(min(1, max(0, x / max(1, en)))) * parca.sure
    }

    private func yaz(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: Adacık

struct Adacik: View {
    @ObservedObject var calan: Calan
    @ObservedObject var durum: Durum
    @ObservedObject var raf: Raf
    let skor: Skor
    let sayac: Sayac
    @ObservedObject var kelime: KelimeSor

    var body: some View {
        let b = durum.boyut
        let kose: CGFloat = durum.acik ? 26 : 11
        let sekil = UnevenRoundedRectangle(bottomLeadingRadius: kose, bottomTrailingRadius: kose, style: .continuous)
        // İçerik hep sabit bir tuvalde durur. Büyüyüp küçülen yalnızca onu gösteren siyah şekil.
        ZStack(alignment: .top) {
            zemin.frame(width: b.width, height: b.height).clipShape(sekil).offset(x: durum.kayma)
            if durum.skorVar {
                SkorGorunumu(skor: skor, durum: durum)
                    .frame(height: durum.barBoyu)
                    .opacity(durum.acik ? 0 : 1)
                    .animation(durum.acik ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: durum.acik)
                    .transition(.opacity)
            }
            ZStack(alignment: .topLeading) {
                if durum.muzikVar, let p = calan.parca {
                    icerik(p).transition(.opacity)
                } else if durum.sayacVar {
                    ozet { SayacOzeti(sayac: sayac, durum: durum) }.transition(.opacity)
                } else if durum.rafDolu {
                    rafOzeti.transition(.opacity)
                } else if durum.cagrildi {
                    ozet { CagriOzeti(sayac: sayac, durum: durum) }.transition(.opacity)
                }
                kapaliBilgi
                satirlar
                if durum.rafGorunur {
                    RafGorunumu(raf: raf, durum: durum)
                        .frame(width: 322, height: 78)
                        .modifier(Belirme(acik: durum.acik, gecikme: durum.muzikVar ? 0.13 : 0.04))
                        .offset(x: 14, y: durum.rafUst)
                        .allowsHitTesting(durum.acik)
                        .transition(.opacity)
                }
            }
            .frame(width: Durum.acikEn, height: Durum.pencere.height, alignment: .topLeading)
            KenarHalkasi(sayac: sayac, durum: durum, kose: kose)
                .frame(width: b.width, height: b.height)
                .offset(x: durum.kayma)
        }
        .frame(width: Durum.pencere.width, height: Durum.pencere.height, alignment: .top)
        .mask(alignment: .top) { sekil.frame(width: b.width, height: b.height).offset(x: durum.kayma) }
        .opacity(durum.gorunur ? 1 : 0)
        .contentShape(Rectangle())
        // Düğme, çubuk ve dosyalar kendi tıklamasını alır. Buraya yalnızca boşluğa yapılan tıklama ulaşır.
        .onTapGesture { durum.kapat?() }
        .environment(\.colorScheme, .dark)
    }

    /// Küçük adacıkta müziğin önüne geçen kısa bilgi ya da sorulan kelime.
    @ViewBuilder private var kapaliBilgi: some View {
        if durum.bilgi != nil || kelime.soru != nil {
            ZStack {
                Color(nsColor: durum.palet[.zemin])
                if let b = durum.bilgi {
                    BilgiGorunumu(b: b, durum: durum)
                } else if let s = kelime.soru {
                    BilgiGorunumu(b: Bilgi(simge: "character.book.closed.fill", yazi: s.kelime, oran: nil), durum: durum)
                }
            }
            .frame(width: durum.ortaEn, height: durum.barBoyu)
            .offset(x: (Durum.acikEn - durum.ortaEn) / 2)
            .opacity(durum.acik ? 0 : 1)
            .animation(durum.acik ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: durum.acik)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder private var satirlar: some View {
        let ara = durum.muzikVar ? 0.13 : 0.04
        if durum.sesGorunur && durum.acik {
            SesSatiri(durum: durum)
                .frame(width: 314, height: 28)
                .offset(x: 18, y: durum.sesUst)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
        if durum.sayacAcik {
            SayacSatiri(sayac: sayac, durum: durum)
                .frame(width: 322, height: 48)
                .modifier(Belirme(acik: durum.acik, gecikme: ara))
                .offset(x: 14, y: durum.sayacUst)
                .allowsHitTesting(durum.acik)
        }
        if durum.kelimeVar {
            KelimeSatiri(kelime: kelime, durum: durum)
                .frame(width: 322, height: 58)
                .modifier(Belirme(acik: durum.acik, gecikme: ara + 0.03))
                .offset(x: 14, y: durum.kelimeUst)
                .allowsHitTesting(durum.acik)
                .transition(.opacity)
        }
    }

    private func ozet<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        v()
            .frame(width: Durum.kapaliEn, height: durum.barBoyu)
            .offset(x: (Durum.acikEn - Durum.kapaliEn) / 2)
            .opacity(durum.acik ? 0 : 1)
            .animation(durum.acik ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: durum.acik)
    }

    @ViewBuilder private var zemin: some View {
        if durum.cam {
            ZStack {
                Cam()
                Color(nsColor: durum.palet[.zemin]).opacity(0.55)
            }
        } else {
            Color(nsColor: durum.palet[.zemin])
        }
    }

    /// Müzik yokken rafta dosya varsa küçük hâlde bu görünür.
    private var rafOzeti: some View {
        HStack(spacing: 7) {
            Image(systemName: "tray.full.fill").foregroundStyle(Color(nsColor: durum.palet[.cizgi]))
            Text("On the shelf: \(raf.dosyalar.count)").foregroundStyle(Color(nsColor: durum.palet[.baslik]))
        }
        .font(.system(size: 12, weight: .medium))
        .frame(width: Durum.kapaliEn, height: durum.barBoyu)
        .offset(x: (Durum.acikEn - Durum.kapaliEn) / 2)
        .opacity(durum.acik ? 0 : 1)
        .animation(durum.acik ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: durum.acik)
    }

    private func icerik(_ p: Parca) -> some View {
        let a = durum.acik
        let bar = durum.barBoyu
        let sol = (Durum.acikEn - Durum.kapaliEn) / 2
        let kucuk = max(14, bar - 8)
        let ust = bar * 0.5
        let kapakBoy: CGFloat = a ? 46 : kucuk
        return ZStack(alignment: .topLeading) {
            // Küçük hâl: yerinden oynamadan solar.
            Text(p.baslik)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                .lineLimit(1)
                .frame(width: Durum.kapaliEn - kucuk - (durum.rafDolu ? 78 : 56), height: bar, alignment: .leading)
                .id("k" + p.baslik)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: p.baslik)
                .offset(x: sol + kucuk + 18)
                .opacity(a ? 0 : 1)
                .animation(a ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: a)

            if durum.rafDolu {
                Text("\(raf.dosyalar.count)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: durum.palet[.zemin]))
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Capsule().fill(Color(nsColor: durum.palet[.dugme])))
                    .offset(x: sol + Durum.kapaliEn - 50, y: (bar - 15) / 2)
                    .opacity(a ? 0 : 1)
                    .animation(a ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.10), value: a)
                    .accessibilityLabel("On the shelf: \(raf.dosyalar.count)")
            }

            // Büyük hâl: yazı ve düğmeler yerlerinde belirir.
            VStack(alignment: .leading, spacing: 2) {
                Text(p.baslik)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                    .lineLimit(1)
                Text(p.sanatci)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
                    .lineLimit(1)
            }
            .frame(width: 200, height: 46, alignment: .leading)
            .id("b" + p.baslik)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: p.baslik)
            .modifier(Belirme(acik: a, gecikme: 0.05))
            .offset(x: 76, y: ust)

            Group {
                if p.sure > 0 { SureCubugu(parca: p, durum: durum) { calan.sar($0) } }
            }
            .frame(width: 314, height: 16)
            .modifier(Belirme(acik: a, gecikme: 0.08))
            .offset(x: 18, y: ust + 54)

            HStack(spacing: 10) {
                dugme("backward.fill", 17, "Previous") { calan.onceki() }
                dugme(p.caliyor ? "pause.fill" : "play.fill", 23, p.caliyor ? "Pause" : "Play") { calan.calDuraklat() }
                dugme("forward.fill", 17, "Next") { calan.sonraki() }
            }
            .frame(width: 314)
            .modifier(Belirme(acik: a, gecikme: 0.11))
            .offset(x: 18, y: ust + 74)
            .allowsHitTesting(a)

            if calan.oynaticilar.count > 1 {
                HStack(spacing: 5) { ForEach(calan.oynaticilar.prefix(3)) { kaynak($0) } }
                    .frame(width: 314, height: 34, alignment: .trailing)
                    .modifier(Belirme(acik: a, gecikme: 0.13))
                    .offset(x: 18, y: ust + 74)
                    .allowsHitTesting(a)
                    .transition(.opacity)
            }

            Button { durum.ayarAc?() } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
            }
            .buttonStyle(BasmaStili(isik: Color(nsColor: durum.palet[.dugme]), en: 30, boy: 30))
            .accessibilityLabel("Settings")
            .modifier(Belirme(acik: a, gecikme: 0.08))
            .offset(x: 311, y: ust + 8)
            .allowsHitTesting(a)

            // Kapak ve çizgiler iki hâl arasında tek parça olarak yer değiştirir.
            kapak
                .frame(width: kapakBoy, height: kapakBoy)
                .clipShape(RoundedRectangle(cornerRadius: a ? 10 : 4, style: .continuous))
                .scaleEffect(p.caliyor ? 1 : 0.88)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: p.caliyor)
                .contentShape(Rectangle())
                .onTapGesture { if a { calan.uygulamayiAc() } }
                .offset(x: a ? 18 : sol + 10, y: a ? ust : (bar - kucuk) / 2)
                .accessibilityLabel("Open the playing app")

            Cizgiler(caliyor: p.caliyor, renk: Color(nsColor: durum.palet[.cizgi]))
                .frame(width: a ? 20 : 16, height: a ? 18 : 13)
                .offset(x: a ? 284 : sol + Durum.kapaliEn - 26, y: a ? ust + 14 : (bar - 13) / 2)
                .allowsHitTesting(false)
        }
    }

    /// Çalan uygulamalardan birine geçme düğmesi.
    private func kaynak(_ o: Oynatici) -> some View {
        let secili = calan.gosterilen == o.id
        let renk = Color(nsColor: durum.palet[.dugme])
        return Button { withAnimation(.easeInOut(duration: 0.25)) { calan.sec(o.id) } } label: {
            Group {
                if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: o.id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable()
                } else {
                    Image(systemName: "play.square.fill").resizable().foregroundStyle(renk)
                }
            }
            .frame(width: 20, height: 20)
            .opacity(secili ? 1 : 0.5)
            .padding(2)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(renk.opacity(secili ? 1 : 0), lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if o.caliyor { Circle().fill(renk).frame(width: 6, height: 6).offset(x: 1, y: -1) }
            }
        }
        .buttonStyle(BasmaStili(isik: renk, en: 24, boy: 24))
        .help(o.baslik)
        .accessibilityLabel("Switch to: \(o.baslik)")
    }

    private var kapak: some View {
        ZStack {
            if let k = calan.kapak {
                Image(decorative: k, scale: 1).resizable().interpolation(.high).scaledToFill()
                    .id(calan.kapakNo)
                    .transition(.opacity)
            } else {
                Color(nsColor: durum.palet[.cizgi]).opacity(0.3)
                Image(systemName: "music.note")
                    .font(.system(size: durum.acik ? 20 : 9, weight: .semibold))
                    .foregroundStyle(Color(nsColor: durum.palet[.cizgi]))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: calan.kapakNo)
    }

    private func dugme(_ s: String, _ boy: CGFloat, _ ad: String, _ islem: @escaping () -> Void) -> some View {
        Button(action: islem) {
            Image(systemName: s)
                .font(.system(size: boy))
                .foregroundStyle(Color(nsColor: durum.palet[.dugme]))
                .contentTransition(.symbolEffect(.replace, options: .speed(2)))
                .animation(.easeOut(duration: 0.15), value: s)
        }
        .buttonStyle(BasmaStili(isik: Color(nsColor: durum.palet[.dugme])))
        .accessibilityLabel(ad)
    }
}

/// Açılırken sırayla netleşir, kapanırken hemen kaybolur.
struct Belirme: ViewModifier {
    let acik: Bool
    let gecikme: Double
    func body(content: Content) -> some View {
        content
            .scaleEffect(acik ? 1 : 0.94, anchor: .top)
            .blur(radius: acik ? 0 : 5)
            .opacity(acik ? 1 : 0)
            .animation(acik ? .easeOut(duration: 0.22).delay(gecikme) : .easeOut(duration: 0.09), value: acik)
    }
}
