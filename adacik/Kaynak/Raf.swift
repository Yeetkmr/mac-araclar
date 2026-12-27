import AppKit
import QuickLookThumbnailing
import SwiftUI

struct RafDosya: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    /// Dosya sonradan taşınırsa izini sürmek için.
    let iz: Data?
    var resim: NSImage

    var guncel: URL {
        var eski = false
        if let iz, let u = try? URL(resolvingBookmarkData: iz, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &eski) { return u }
        return url
    }

    static func == (a: RafDosya, b: RafDosya) -> Bool { a.id == b.id && a.resim === b.resim }
}

/// Dosyaların kendisini değil yerlerini tutar. Raftan silmek dosyayı silmez.
@MainActor
final class Raf: ObservableObject {
    @Published private(set) var dosyalar: [RafDosya] = []
    /// Raftan dışarı sürüklenirken adacık bunu yeni gelen dosya sanmasın.
    var kendiSuruklemesi = false
    var suruklemeBitti: (() -> Void)?

    func ekle(_ gelen: [URL]) {
        for u in gelen where !dosyalar.contains(where: { $0.guncel.path == u.path }) {
            let d = RafDosya(url: u, iz: try? u.bookmarkData(), resim: NSWorkspace.shared.icon(forFile: u.path))
            dosyalar.append(d)
            onizle(d)
        }
    }

    func cikar(_ idler: [UUID]) { dosyalar.removeAll { idler.contains($0.id) } }
    func bosalt() { dosyalar = [] }

    private func onizle(_ d: RafDosya) {
        let istek = QLThumbnailGenerator.Request(fileAt: d.url, size: CGSize(width: 48, height: 48), scale: 2,
                                                 representationTypes: .thumbnail)
        let id = d.id
        QLThumbnailGenerator.shared.generateBestRepresentation(for: istek) { [weak self] r, _ in
            guard let resim = r?.nsImage else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let i = self.dosyalar.firstIndex(where: { $0.id == id }) else { return }
                    self.dosyalar[i].resim = resim
                }
            }
        }
    }

    func airdrop() {
        let u = dosyalar.map(\.guncel)
        guard !u.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: u) else { return }
        NSApp.activate(ignoringOtherApps: true)
        s.perform(withItems: u)
    }
}

// MARK: Rafa bırakma

/// Pencerenin en altındaki görünüm: dışarıdan gelen dosyaları karşılar.
final class BirakmaView: NSView {
    var uygunMu: ((NSPoint) -> Bool)?
    var ustunde: ((Bool) -> Void)?
    var birakildi: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func karar(_ s: NSDraggingInfo) -> NSDragOperation {
        let tamam = uygunMu?(s.draggingLocation) ?? false
        ustunde?(tamam)
        guard tamam else { return [] }
        let m = s.draggingSourceOperationMask
        return m.contains(.copy) ? .copy : m.contains(.link) ? .link : m.contains(.generic) ? .generic : []
    }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { karar(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { karar(s) }
    override func draggingExited(_ s: NSDraggingInfo?) { ustunde?(false) }
    override func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let u = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !u.isEmpty else { return false }
        birakildi?(u)
        return true
    }
}

// MARK: Raftan sürükleme

final class SurukleNSView: NSView, NSDraggingSource {
    var dosyalar: [RafDosya] = []
    weak var raf: Raf?
    private var basilan: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) { basilan = e }

    override func mouseUp(with e: NSEvent) {
        basilan = nil
        if e.clickCount == 2, dosyalar.count == 1 { NSWorkspace.shared.open(dosyalar[0].guncel) }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let b = basilan, let raf else { return }
        let uzak = hypot(e.locationInWindow.x - b.locationInWindow.x, e.locationInWindow.y - b.locationInWindow.y)
        guard uzak > 3 else { return }
        basilan = nil
        let ogeler: [NSDraggingItem] = dosyalar.enumerated().compactMap { i, d in
            let u = d.guncel
            guard FileManager.default.fileExists(atPath: u.path) else { return nil }
            let o = NSDraggingItem(pasteboardWriter: u as NSURL)
            let k = CGFloat(min(i, 4)) * 4
            o.setDraggingFrame(NSRect(x: bounds.midX - 24 + k, y: bounds.midY - 24 - k, width: 48, height: 48), contents: d.resim)
            return o
        }
        guard !ogeler.isEmpty else {
            // Dosya silinmişse raftan da düşsün.
            raf.cikar(dosyalar.map(\.id))
            return
        }
        raf.kendiSuruklemesi = true
        beginDraggingSession(with: ogeler, event: b, source: self)
    }

    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation {
        // Finder'dan sürüklemekle aynı davranır.
        c == .outsideApplication ? [.copy, .move, .link, .generic] : []
    }

    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        raf?.kendiSuruklemesi = false
        if !operation.isEmpty { raf?.cikar(dosyalar.map(\.id)) }
        raf?.suruklemeBitti?()
    }
}

struct Surukle: NSViewRepresentable {
    let dosyalar: [RafDosya]
    let raf: Raf
    func makeNSView(context: Context) -> SurukleNSView { SurukleNSView(frame: .zero) }
    func updateNSView(_ v: SurukleNSView, context: Context) {
        v.dosyalar = dosyalar
        v.raf = raf
    }
}

// MARK: Görünüm

struct RafGorunumu: View {
    @ObservedObject var raf: Raf
    @ObservedObject var durum: Durum

    var body: some View {
        let renk = Color(nsColor: durum.palet[.dugme])
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(renk.opacity(durum.hedef ? 0.24 : 0.10))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(renk.opacity(durum.surukleniyor ? 0.9 : 0),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                if raf.dosyalar.isEmpty {
                    Label(durum.hedef ? "Bırak" : "Buraya sürükle", systemImage: "tray.and.arrow.down.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if raf.dosyalar.count > 1 { hepsi }
                            ForEach(raf.dosyalar) { d in
                                kutu(d).transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, 8)
                        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: raf.dosyalar.map(\.id))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .scaleEffect(durum.hedef ? 1.02 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: durum.hedef)
            .animation(.easeOut(duration: 0.15), value: durum.surukleniyor)

            if !raf.dosyalar.isEmpty || (!durum.muzikVar && !durum.sayacAcik) {
                VStack(spacing: 0) {
                    if !raf.dosyalar.isEmpty {
                        dugme("dot.radiowaves.left.and.right", "AirDrop ile gönder") { raf.airdrop() }
                        dugme("xmark.bin.fill", "Rafı boşalt") { raf.bosalt() }
                    }
                    if !durum.muzikVar && !durum.sayacAcik { dugme("gearshape.fill", "Ayarlar") { durum.ayarAc?() } }
                }
                .frame(width: 30)
            }
        }
    }

    private func kutu(_ d: RafDosya) -> some View {
        VStack(spacing: 3) {
            Image(nsImage: d.resim).resizable().scaledToFit().frame(width: 42, height: 42)
            Text(d.url.lastPathComponent)
                .font(.system(size: 9)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(Color(nsColor: durum.palet[.yazi]))
        }
        .frame(width: 58, height: 66)
        .overlay { Surukle(dosyalar: [d], raf: raf) }
        .overlay(alignment: .topTrailing) {
            Button { raf.cikar([d.id]) } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.7))
                    .font(.system(size: 13))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(d.url.lastPathComponent) dosyasını raftan çıkar")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(d.url.lastPathComponent)
    }

    private var hepsi: some View {
        VStack(spacing: 3) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color(nsColor: durum.palet[.dugme]))
                .frame(width: 42, height: 42)
            Text("Hepsi (\(raf.dosyalar.count))")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
        }
        .frame(width: 58, height: 66)
        .overlay { Surukle(dosyalar: raf.dosyalar, raf: raf) }
    }

    private func dugme(_ s: String, _ ad: String, _ islem: @escaping () -> Void) -> some View {
        Button(action: islem) {
            Image(systemName: s).font(.system(size: 13)).foregroundStyle(Color(nsColor: durum.palet[.dugme]))
        }
        .buttonStyle(BasmaStili(isik: Color(nsColor: durum.palet[.dugme]), en: 30, boy: 25))
        .accessibilityLabel(ad)
    }
}
