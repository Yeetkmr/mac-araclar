import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import Translation
import Vision

/// Seçili kelimeyi deftere, ekrandaki yazıyı panoya alır.
@MainActor
final class Yakalama {
    private let depo: Depo
    private let balon = Balon()
    private var suruyor = false
    private var pencere: NSWindow?

    init(depo: Depo) { self.depo = depo }

    // MARK: Kelime

    func kelime() {
        guard !suruyor else { return }
        guard Yapistirici.izinVar else {
            Yapistirici.izinIste()
            balon.goster("Önce Pano'ya Erişilebilirlik izni ver", "Sistem Ayarları, Gizlilik ve Güvenlik")
            return
        }
        suruyor = true
        Task { @MainActor in
            defer { suruyor = false }
            // Kısayolun tuşları bırakılmadan ⌘C gönderilirse uygulama başka bir kısayol sanabilir.
            for _ in 0..<40 where !NSEvent.modifierFlags.intersection([.command, .control]).isEmpty { await bekle(0.025) }
            let baglam = Self.seciliBaglam()
            var secili = baglam.secili
            if secili == nil { secili = await kopyala() }
            let s = (secili ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !s.isEmpty else { balon.goster("Önce bir kelime seç", "Sonra ⌃⌘K"); return }
            guard s.count <= 60, !s.contains(where: \.isNewline) else {
                balon.goster("Bu çok uzun", "Tek kelime ya da kısa bir kalıp seç")
                return
            }
            guard let id = depo.kelimeEkle(s, cumle: baglam.cumle) else { return }
            if let a = depo.al(id)?.ad { balon.goster(s, a); return }
            balon.goster(s, "Çevriliyor…")
            switch await Ceviri.cevir(s) {
            case .tamam(let t):
                // Bu arada elle yazıldıysa ona dokunma.
                if depo.al(id)?.ad == nil { depo.adlandir(id, t) }
                balon.goster(s, depo.al(id)?.ad ?? t)
            case .dilYok:
                balon.goster(s, "Deftere yazıldı. Çeviri için dili indir.")
                ceviriPenceresi()
            case .olmadi:
                balon.goster(s, "Deftere yazıldı, Türkçesini Pano'da ekleyebilirsin")
            }
        }
    }

    private func bekle(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    /// Seçimi ⌘C ile alır, sonra panoyu eski hâline getirir.
    private func kopyala() async -> String? {
        let p = NSPasteboard.general
        let eski: [NSPasteboardItem] = (p.pasteboardItems ?? []).map { o in
            let y = NSPasteboardItem()
            for t in o.types { if let d = o.data(forType: t) { y.setData(d, forType: t) } }
            return y
        }
        let once = p.changeCount
        let k = CGEventSource(stateID: .combinedSessionState)
        for bas in [true, false] {
            let e = CGEvent(keyboardEventSource: k, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: bas)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        for _ in 0..<30 where p.changeCount == once {
            await bekle(0.02)
            depo.panoyuGoz()
        }
        guard p.changeCount != once else { return nil }
        let s = p.string(forType: .string)
        p.clearContents()
        if !eski.isEmpty { p.writeObjects(eski) }
        depo.panoyuGoz()
        return s
    }

    /// Uygulama izin veriyorsa seçimi ve içinde geçtiği cümleyi doğrudan okur.
    private static func seciliBaglam() -> (secili: String?, cumle: String?) {
        func oku(_ o: AXUIElement, _ ad: String) -> CFTypeRef? {
            var d: CFTypeRef?
            return AXUIElementCopyAttributeValue(o, ad as CFString, &d) == .success ? d : nil
        }
        let sistem = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sistem, 0.4)
        guard let h = oku(sistem, "AXFocusedUIElement"), CFGetTypeID(h) == AXUIElementGetTypeID() else { return (nil, nil) }
        let o = h as! AXUIElement
        guard let s = oku(o, "AXSelectedText") as? String, !s.isEmpty else { return (nil, nil) }
        guard let metin = oku(o, "AXValue") as? String, let r = oku(o, "AXSelectedTextRange"),
              CFGetTypeID(r) == AXValueGetTypeID() else { return (s, nil) }
        var a = CFRange()
        guard AXValueGetValue(r as! AXValue, .cfRange, &a) else { return (s, nil) }
        let n = metin as NSString
        guard a.location >= 0, a.length >= 0, a.location + a.length <= n.length else { return (s, nil) }
        var bulunan: String?
        n.enumerateSubstrings(in: NSRange(location: 0, length: n.length), options: .bySentences) { t, yer, _, dur in
            if a.location >= yer.location, a.location < yer.location + yer.length {
                bulunan = t
                dur.pointee = true
            }
        }
        let c = bulunan?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (s, c.count > s.count && c.count < 400 ? c : nil)
    }

    // MARK: Ekrandan yazı

    func ekranOku() {
        guard !suruyor else { return }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            balon.goster("Pano'ya ekran kaydı izni ver", "Sonra Pano'yu kapatıp aç")
            return
        }
        suruyor = true
        let y = FileManager.default.temporaryDirectory.appendingPathComponent("pano-" + UUID().uuidString + ".png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", y.path]
        p.terminationHandler = { [weak self] _ in
            let s = Self.yaziyiBul(y)
            try? FileManager.default.removeItem(at: y)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.okundu(s) } }
        }
        do { try p.run() } catch { suruyor = false }
    }

    /// nil: seçimden vazgeçildi.
    private func okundu(_ s: String?) {
        suruyor = false
        guard let s else { return }
        guard !s.isEmpty else { balon.goster("Burada yazı bulamadım", "Biraz daha geniş seçmeyi dene"); return }
        depo.metinKoy(s)
        balon.goster("Yazı kopyalandı", String(s.prefix(80)).replacingOccurrences(of: "\n", with: " "))
    }

    nonisolated private static func yaziyiBul(_ u: URL) -> String? {
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        let var_ = (try? r.supportedRecognitionLanguages()) ?? []
        let diller = ["en-US", "tr-TR"].filter { var_.contains($0) }
        if !diller.isEmpty { r.recognitionLanguages = diller }
        r.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(url: u, options: [:]).perform([r]) } catch { return "" }
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: Çeviri dili

    /// Apple'ın dil indirme sorusu bir pencere ister, o yüzden küçük bir pencere açılır.
    func ceviriPenceresi() {
        guard #available(macOS 15, *) else { return }
        if pencere == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: DilPenceresi()))
            w.title = "Pano: kelime çevirisi"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            pencere = w
        }
        NSApp.activate(ignoringOtherApps: true)
        pencere?.makeKeyAndOrderFront(nil)
    }
}

/// Çeviri tamamen bu Mac'te yapılır, kelimeler hiçbir yere gönderilmez.
enum Ceviri {
    enum Sonuc { case tamam(String), dilYok, olmadi }

    static let kaynak = Locale.Language(identifier: "en")
    static let hedef = Locale.Language(identifier: "tr")

    static func cevir(_ s: String) async -> Sonuc {
        guard #available(macOS 26, *) else { return .olmadi }
        guard await LanguageAvailability().status(from: kaynak, to: hedef) == .installed else { return .dilYok }
        let o = TranslationSession(installedSource: kaynak, target: hedef)
        guard let c = try? await o.translate(s) else { return .olmadi }
        let t = c.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? .olmadi : .tamam(t)
    }
}

@available(macOS 15, *)
struct DilPenceresi: View {
    @Yerel private var ayar: TranslationSession.Configuration?
    @Yerel private var yazi = "Kelimelerin Türkçesini göstermek için İngilizce ve Türkçe çeviri dilleri bir kez indirilmeli. Çeviri bu Mac'te yapılır."

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(yazi).fixedSize(horizontal: false, vertical: true)
            Button("Dilleri indir") {
                if ayar == nil {
                    ayar = TranslationSession.Configuration(source: Ceviri.kaynak, target: Ceviri.hedef)
                } else {
                    ayar?.invalidate()
                }
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 340)
        .translationTask(ayar) { o in
            do {
                try await o.prepareTranslation()
                yazi = "Tamam. Herhangi bir yerde bir kelime seçip ⌃⌘K'ye bas."
            } catch {
                yazi = "İndirilemedi. Sistem Ayarları'nda Genel, Dil ve Bölge, Çeviri Dilleri bölümünden de indirebilirsin."
            }
        }
    }
}

// MARK: Balon

@MainActor
final class BalonYazisi: ObservableObject {
    @Published var baslik = ""
    @Published var alt = ""
}

/// Farenin yanında birkaç saniye görünen küçük bilgi. Odağı almaz.
@MainActor
final class Balon {
    private let yazi = BalonYazisi()
    private var panel: NSPanel?
    private var kapama: DispatchWorkItem?

    func goster(_ baslik: String, _ alt: String) {
        yazi.baslik = baslik
        yazi.alt = alt
        let p = panel ?? kur()
        panel = p
        if !p.isVisible {
            let f = NSEvent.mouseLocation
            let e = (NSScreen.screens.first { $0.frame.contains(f) } ?? NSScreen.main)?.visibleFrame ?? .zero
            p.setFrameOrigin(NSPoint(x: min(max(f.x - 150, e.minX + 8), e.maxX - 308), y: min(max(f.y + 18, e.minY + 8), e.maxY - 88)))
        }
        p.orderFrontRegardless()
        kapama?.cancel()
        let i = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        kapama = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: i)
    }

    private func kur() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let v = NSHostingView(rootView: BalonGorunumu(y: yazi))
        v.sizingOptions = []
        p.contentView = v
        return p
    }
}

struct BalonGorunumu: View {
    @ObservedObject var y: BalonYazisi

    var body: some View {
        VStack(spacing: 2) {
            Text(y.baslik).font(.system(size: 15, weight: .bold)).foregroundStyle(Renkler.baslik).lineLimit(1)
            Text(y.alt).font(.system(size: 12)).foregroundStyle(Renkler.yazi).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Renkler.zemin))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Renkler.vurgu.opacity(0.4)))
        .frame(width: 300, height: 80)
    }
}
