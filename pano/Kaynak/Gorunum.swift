import AppKit
import SwiftUI

enum Renkler {
    static let zemin = Color.black
    static let vurgu = Color.white
    static let baslik = Color.white
    static let yazi = Color(white: 0.62)
    static let link = Color(red: 0.35, green: 0.66, blue: 1.00)
}

@MainActor
final class PanoDurumu: ObservableObject {
    @Published var ara = "" { didSet { if ara != oldValue { secili = 0 } } }
    @Published var suzgec = Suzgec.hepsi { didSet { if suzgec != oldValue { secili = 0 } } }
    @Published var secili = 0
    @Published var acilis = 0
    @Published var adOdakta = false
    @Published var izinYok = false
    @Published var kisayol: Kisayol {
        didSet { UserDefaults.standard.set(kisayol.rawValue, forKey: "kisayol"); kisayolDegisti?() }
    }
    var kisayolDegisti: (() -> Void)?
    var yapistir: ((Kayit) -> Void)?
    var ceviriHazirla: (() -> Void)?
    var ekranOku: (() -> Void)?

    init() { kisayol = Kisayol(rawValue: UserDefaults.standard.string(forKey: "kisayol") ?? "") ?? .cmdShiftV }

    /// Her kelime ayrı aranır. Türkçe karakter ve büyük küçük harf fark etmez.
    func liste(_ hepsi: [Kayit]) -> [Kayit] {
        let s = hepsi.filter { suzgec.uyar($0) }
        let kelimeler = Self.sade(ara).split(separator: " ").map(String.init)
        guard !kelimeler.isEmpty else { return s }
        return s.filter { k in
            let m = Self.sade((k.ad ?? "") + " " + String(k.metin.prefix(5000)) + " " + (k.cumle ?? ""))
            return kelimeler.allSatisfy { m.contains($0) }
        }
    }

    private static func sade(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ı", with: "i")
    }
}

struct PanoGorunumu: View {
    @ObservedObject var depo: Depo
    @ObservedObject var durum: PanoDurumu
    @FocusState private var odak: Bool
    @Yerel private var oto = Guncelleyici.acikMi

    var body: some View {
        let l = durum.liste(depo.kayitlar)
        let sec = l.indices.contains(durum.secili) ? l[durum.secili] : nil
        VStack(spacing: 0) {
            ust
            suzgecler
            Rectangle().fill(Renkler.vurgu.opacity(0.2)).frame(height: 1)
            if l.isEmpty {
                Text(bosYazi)
                    .foregroundStyle(Renkler.yazi).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    listeGorunumu(l).frame(width: 330)
                    Rectangle().fill(Renkler.vurgu.opacity(0.2)).frame(width: 1)
                    if let sec { Onizleme(k: sec, depo: depo, durum: durum).id(sec.id) } else { Spacer() }
                }
            }
            alt(sec)
        }
        .font(.system(size: 13))
        .frame(width: 760, height: 480)
        .background(Renkler.zemin)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Renkler.vurgu.opacity(0.35)))
        .environment(\.colorScheme, .dark)
        .tint(Renkler.link)
        .onChange(of: durum.acilis) { _, _ in odak = true }
        .onAppear { odak = true }
    }

    private var bosYazi: String {
        if durum.suzgec == .kelime && durum.ara.isEmpty { return "Select a word anywhere and press ⌃⌘K." }
        return depo.kayitlar.isEmpty ? "Copy something and it will show up here." : "No matches."
    }

    private var ust: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Renkler.vurgu)
            TextField("Search what you copied", text: $durum.ara)
                .textFieldStyle(.plain).font(.system(size: 18)).foregroundStyle(Renkler.baslik).focused($odak)
            Menu {
                Picker("Shortcut to open", selection: $durum.kisayol) { ForEach(Kisayol.allCases, id: \.self) { Text($0.ad).tag($0) } }
                Toggle("Pause recording", isOn: $depo.duraklatildi)
                Toggle("Open at login", isOn: Binding(get: { Giris.acik }, set: { Giris.acik = $0; durum.objectWillChange.send() }))
                Toggle("Update automatically", isOn: $oto)
                Divider()
                Button("Set up word translation") { durum.ceviriHazirla?() }
                Button("Copy text from screen (⌃⌘T)") { durum.ekranOku?() }
                Divider()
                Button("Clear history (keeps pinned)") { depo.temizle() }
                Button("Quit Pano") { NSApp.terminate(nil) }
                Divider()
                Button("Update Now") { Task { @MainActor in _ = await Guncelleyici.ortak?.simdiBak() } }
                Text("Version \(Guncelleyici.surum)")
            } label: { Image(systemName: "gearshape.fill").foregroundStyle(Renkler.yazi) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Settings")
                .onChange(of: oto) { _, y in Guncelleyici.acikMi = y }
        }
        .padding(.horizontal, 18).frame(height: 54)
        .background(TasimaAlani())
    }

    private var suzgecler: some View {
        HStack(spacing: 6) {
            ForEach(Suzgec.allCases, id: \.self) { s in
                let a = durum.suzgec == s
                Button(s.rawValue) { durum.suzgec = s }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(a ? .black : Renkler.baslik)
                    .padding(.horizontal, 11).padding(.vertical, 4)
                    .background(Capsule().fill(a ? Renkler.vurgu : Renkler.vurgu.opacity(0.14)))
            }
            Spacer()
            if depo.duraklatildi { Text("Recording paused").font(.system(size: 11)).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .background(TasimaAlani())
    }

    private func listeGorunumu(_ l: [Kayit]) -> some View {
        ScrollViewReader { kaydir in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(l.enumerated()), id: \.element.id) { i, k in
                        Satir(k: k, sira: i, secili: i == durum.secili)
                            .onTapGesture(count: 2) { durum.yapistir?(k) }
                            .simultaneousGesture(TapGesture().onEnded { durum.secili = i })
                    }
                }
                .padding(8)
            }
            .onChange(of: durum.secili) { _, i in if l.indices.contains(i) { kaydir.scrollTo(l[i].id) } }
            .onChange(of: durum.acilis) { _, _ in if let i = l.first?.id { kaydir.scrollTo(i, anchor: .top) } }
        }
    }

    private func alt(_ k: Kayit?) -> some View {
        HStack(spacing: 14) {
            if durum.izinYok {
                Button("Allow automatic pasting") { Yapistirici.izinSayfasi() }
                    .help(Yapistirici.izinYolu)
                    .buttonStyle(.plain).foregroundStyle(.orange)
            }
            Spacer()
            tus("↩", durum.izinYok ? "copy" : "paste")
            tus("⌘↩", "copy only")
            tus("⌘P", k?.sabit == true ? "unpin" : "pin")
            tus("⌘⌫", "delete")
            tus("⇥", "type")
        }
        .font(.system(size: 11)).foregroundStyle(Renkler.yazi)
        .padding(.horizontal, 16).frame(height: 32)
        .background(TasimaAlani())
        .background(Renkler.vurgu.opacity(0.08))
    }

    private func tus(_ t: String, _ a: String) -> some View {
        HStack(spacing: 4) { Text(t).foregroundStyle(Renkler.baslik); Text(a) }
    }
}

@MainActor
struct Satir: View {
    let k: Kayit
    let sira: Int
    let secili: Bool

    var body: some View {
        HStack(spacing: 10) {
            simge.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(k.tur == .kelime ? k.metin : k.ad ?? ozet).lineLimit(1).foregroundStyle(k.tur == .link ? Renkler.link : Renkler.baslik)
                Text(altYazi).font(.system(size: 10)).lineLimit(1).foregroundStyle(Renkler.yazi)
            }
            Spacer(minLength: 4)
            if k.sabit && k.tur != .kelime { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Renkler.vurgu) }
            if sira < 9 { Text("⌘\(sira + 1)").font(.system(size: 10).monospacedDigit()).foregroundStyle(Renkler.yazi) }
        }
        .padding(.horizontal, 10).frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Renkler.vurgu.opacity(secili ? 0.17 : 0)))
        .contentShape(Rectangle())
    }

    private var altYazi: String {
        if k.tur == .kelime { return k.ad ?? "No translation yet, add it on the right" }
        return k.ad != nil ? ozet : Self.zaman(k.tarih)
    }

    private var ozet: String {
        switch k.tur {
        case .dosya:
            let y = k.metin.split(separator: "\n")
            let ilk = y.first.map { URL(fileURLWithPath: String($0)).lastPathComponent } ?? ""
            return y.count > 1 ? "\(ilk) and \(y.count - 1) more" : ilk
        case .resim: return "Image, \(k.metin)"
        default: return k.metin.prefix(200).split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
    }

    @ViewBuilder private var simge: some View {
        switch k.tur {
        case .renk:
            RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: Onizleme.renk(k.metin) ?? .gray))
        case .resim:
            if let r = Kucuk.al(k.resim) { Image(nsImage: r).resizable().scaledToFill().frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 6)) }
        default:
            if let i = Kucuk.simge(k.uygulama) {
                Image(nsImage: i).resizable()
            } else {
                Image(systemName: k.tur == .kelime ? "character.book.closed.fill" : k.tur == .link ? "link" : k.tur == .dosya ? "doc.fill" : "text.alignleft").foregroundStyle(Renkler.vurgu)
            }
        }
    }

    private static let bicim: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.unitsStyle = .short
        return f
    }()

    static func zaman(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 60 ? "just now" : bicim.localizedString(for: d, relativeTo: Date())
    }
}

/// Küçük görseller ve uygulama simgeleri bir kez yüklenir, liste kayarken takılmaz.
@MainActor
enum Kucuk {
    private static let bellek = NSCache<NSString, NSImage>()

    static func al(_ ad: String?) -> NSImage? {
        guard let ad else { return nil }
        if let r = bellek.object(forKey: ad as NSString) { return r }
        guard let k = CGImageSourceCreateWithURL(Depo.klasor.appendingPathComponent(ad) as CFURL, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(k, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900,
              ] as CFDictionary) else { return nil }
        let r = NSImage(cgImage: c, size: NSSize(width: c.width, height: c.height))
        bellek.setObject(r, forKey: ad as NSString)
        return r
    }

    static func simge(_ id: String?) -> NSImage? {
        guard let id else { return nil }
        if let r = bellek.object(forKey: ("app:" + id) as NSString) { return r }
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let r = NSWorkspace.shared.icon(forFile: u.path)
        bellek.setObject(r, forKey: ("app:" + id) as NSString)
        return r
    }
}

@MainActor
struct Onizleme: View {
    let k: Kayit
    @ObservedObject var depo: Depo
    @ObservedObject var durum: PanoDurumu
    @Yerel private var ad: String
    @FocusState private var adOdak: Bool

    init(k: Kayit, depo: Depo, durum: PanoDurumu) {
        self.k = k
        self.depo = depo
        self.durum = durum
        _ad = Yerel(initialValue: k.ad ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if k.sabit {
                TextField(k.tur == .kelime ? "Type the Turkish meaning" : "Name this item", text: $ad)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(Renkler.baslik)
                    .focused($adOdak)
                    .onSubmit { depo.adlandir(k.id, ad); durum.acilis += 1 }
                    .onChange(of: adOdak) { _, o in
                        durum.adOdakta = o
                        if !o { depo.adlandir(k.id, ad) }
                    }
            }
            icerik.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(bilgi).font(.system(size: 11)).foregroundStyle(Renkler.yazi)
        }
        .padding(16)
        .onDisappear { if adOdak { durum.adOdakta = false } }
    }

    @ViewBuilder private var icerik: some View {
        switch k.tur {
        case .resim:
            if let r = Kucuk.al(k.resim) { Image(nsImage: r).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) }
        case .kelime:
            VStack(alignment: .leading, spacing: 12) {
                Text(k.metin).font(.system(size: 26, weight: .bold)).foregroundStyle(Renkler.vurgu)
                if let c = k.cumle { Text(c).font(.system(size: 14)).foregroundStyle(Renkler.baslik) }
            }
            .textSelection(.enabled)
        case .renk:
            RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: Self.renk(k.metin) ?? .gray)).frame(height: 150)
        default:
            ScrollView {
                Text(k.metin.prefix(20_000)).textSelection(.enabled)
                    .foregroundStyle(k.tur == .link ? Renkler.link : Renkler.baslik)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var bilgi: String {
        var p = [Satir.zaman(k.tarih)]
        if k.tur == .metin { p.append("\(k.metin.count) characters, \(k.metin.split(whereSeparator: \.isWhitespace).count) words") }
        if k.tur == .resim || k.tur == .renk { p.append(k.metin) }
        return p.joined(separator: " · ")
    }

    static func renk(_ s: String) -> NSColor? {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst().map(String.init).joined()
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
