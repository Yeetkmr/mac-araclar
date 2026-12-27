import AppKit
import SwiftUI

struct Soru: Equatable {
    let kelime: String
    let anlam: String
    let cumle: String
}

/// Pano'da biriken kelimeleri aralıklı tekrarla sorar. Bilinen kelime giderek seyrek gelir.
@MainActor
final class KelimeSor: ObservableObject {
    @Published private(set) var soru: Soru?
    @Published var gosterildi = false
    @Published var acik: Bool { didSet { UserDefaults.standard.set(acik, forKey: "kelimeSor"); if !acik { soru = nil } } }
    @Published var aralik: Int { didSet { UserDefaults.standard.set(aralik, forKey: "kelimeAralik") } }
    var uygunMu: () -> Bool = { true }

    private static let dosya = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Pano/kelimeler.json")
    /// Kutu numarasına göre kaç saat sonra yeniden sorulacağı.
    private static let beklemeler: [Double] = [0.5, 24, 72, 168, 384, 840]
    /// Kelime -> [kutu, sıradaki soruluş anı]
    private var ilerleme: [String: [Double]]
    private var sonSoru = Date()
    private var zamanlayici: Timer?
    private var kapama: DispatchWorkItem?

    init() {
        let u = UserDefaults.standard
        acik = u.object(forKey: "kelimeSor") as? Bool ?? true
        aralik = u.object(forKey: "kelimeAralik") as? Int ?? 30
        ilerleme = u.dictionary(forKey: "kelimeIlerleme") as? [String: [Double]] ?? [:]
    }

    func basla() {
        let z = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.bak() } }
        z.tolerance = 5
        RunLoop.main.add(z, forMode: .common)
        zamanlayici = z
    }

    private func bak() {
        guard acik, soru == nil, Date().timeIntervalSince(sonSoru) > Double(aralik) * 60, uygunMu() else { return }
        _ = sor()
    }

    /// Sırası gelen kelime yoksa false döner.
    @discardableResult
    func sor(hemen: Bool = false) -> Bool {
        guard let d = try? Data(contentsOf: Self.dosya),
              let l = try? JSONDecoder().decode([[String: String]].self, from: d) else { return false }
        let simdi = Date().timeIntervalSince1970
        var adaylar: [(an: Double, soru: Soru)] = []
        for m in l {
            guard let k = m["k"], let t = m["t"], !t.isEmpty else { continue }
            let i = ilerleme[k] ?? []
            let an = i.count == 2 ? i[1] : 0
            if hemen || an <= simdi { adaylar.append((an, Soru(kelime: k, anlam: t, cumle: m["c"] ?? ""))) }
        }
        guard let s = adaylar.min(by: { $0.an < $1.an }) else { return false }
        sonSoru = Date()
        gosterildi = false
        soru = s.soru
        // Bakılmazsa ortada kalmaz.
        kapama?.cancel()
        let i = DispatchWorkItem { [weak self] in
            guard let self, !self.gosterildi else { return }
            self.soru = nil
        }
        kapama = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: i)
        return true
    }

    func cevapla(bildi: Bool) {
        guard let s = soru else { return }
        let i = ilerleme[s.kelime] ?? []
        let eski = i.count == 2 ? Int(i[0]) : 0
        let kutu = bildi ? min(eski + 1, Self.beklemeler.count - 1) : 0
        ilerleme[s.kelime] = [Double(kutu), Date().timeIntervalSince1970 + Self.beklemeler[kutu] * 3600]
        UserDefaults.standard.set(ilerleme, forKey: "kelimeIlerleme")
        kapama?.cancel()
        sonSoru = Date()
        soru = nil
    }
}

/// Açık adacıkta soru ve cevap.
struct KelimeSatiri: View {
    @ObservedObject var kelime: KelimeSor
    @ObservedObject var durum: Durum

    var body: some View {
        let renk = Color(nsColor: durum.palet[.dugme])
        HStack(spacing: 6) {
            if let s = kelime.soru {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.kelime).font(.system(size: 14, weight: .bold)).foregroundStyle(renk).lineLimit(1)
                    Text(kelime.gosterildi ? s.anlam : s.cumle.isEmpty ? "What does it mean?" : s.cumle)
                        .font(.system(size: 11, weight: kelime.gosterildi ? .semibold : .regular))
                        .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if kelime.gosterildi {
                    dugme("Forgot", dolu: false) { kelime.cevapla(bildi: false) }
                    dugme("Knew it", dolu: true) { kelime.cevapla(bildi: true) }
                } else {
                    dugme("Show", dolu: true) { withAnimation(.easeOut(duration: 0.15)) { kelime.gosterildi = true } }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(renk.opacity(0.10)))
    }

    private func dugme(_ s: String, dolu: Bool, _ islem: @escaping () -> Void) -> some View {
        let renk = Color(nsColor: durum.palet[.dugme])
        return Button(action: islem) {
            Text(s).font(.system(size: 11, weight: .semibold)).fixedSize()
                .foregroundStyle(dolu ? Color(nsColor: durum.palet[.zemin]) : renk)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(renk.opacity(dolu ? 1 : 0.18)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
