import AppKit
import SwiftUI

/// Adacık tam ekranda gizlidir. Şarj gibi önemli bilgiler orada bu ayrı küçük pencerede görünür.
@MainActor
final class TamEkran: ObservableObject {
    @Published private(set) var bilgi: Bilgi?
    @Published private(set) var acik = false

    private static let boyut = CGSize(width: 280, height: 60)
    private let durum: Durum
    private var panel: AdacikPaneli?
    private var isi: DispatchWorkItem?

    init(durum: Durum) { self.durum = durum }

    /// Öndeki alanda ekranın tamamını kaplayan sıradan bir pencere var mı? Normal pencereler menü çubuğunun altında başlar.
    static func suAnMi(_ e: NSScreen) -> Bool {
        guard let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return l.contains { w in
            guard w["kCGWindowLayer"] as? Int == 0, let b = w["kCGWindowBounds"] as? [String: Any],
                  let x = b["X"] as? Double, let y = b["Y"] as? Double,
                  let en = b["Width"] as? Double, let boy = b["Height"] as? Double else { return false }
            return abs(x) < 1 && abs(y) < 1 && en >= Double(e.frame.width) - 1 && boy >= Double(e.frame.height) - 1
        }
    }

    func goster(_ b: Bilgi, _ e: NSScreen) {
        let p = panel ?? kur()
        panel = p
        p.setFrame(NSRect(x: (e.frame.midX - Self.boyut.width / 2).rounded(), y: e.frame.maxY - Self.boyut.height,
                          width: Self.boyut.width, height: Self.boyut.height), display: true)
        p.orderFrontRegardless()
        bilgi = b
        isi?.cancel()
        withAnimation(Durum.acilma) { acik = true }
        let i = DispatchWorkItem { [weak self] in self?.kapat() }
        isi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + b.sure, execute: i)
    }

    private func kapat() {
        withAnimation(Durum.kapanma) { acik = false }
        let i = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        isi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: i)
    }

    private func kur() -> AdacikPaneli {
        let p = AdacikPaneli(contentRect: NSRect(origin: .zero, size: Self.boyut),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = true
        p.animationBehavior = .none
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let v = NSHostingView(rootView: TamEkranGorunumu(t: self, durum: durum))
        v.sizingOptions = []
        v.safeAreaRegions = []
        p.contentView = v
        return p
    }
}

struct TamEkranGorunumu: View {
    @ObservedObject var t: TamEkran
    @ObservedObject var durum: Durum

    var body: some View {
        ZStack(alignment: .top) {
            if let b = t.bilgi {
                BilgiGorunumu(b: b, durum: durum)
                    .frame(width: 240, height: 34)
                    .background(Color(nsColor: durum.palet[.zemin]))
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous))
                    .offset(y: t.acik ? 0 : -42)
            }
        }
        .frame(width: 280, height: 60, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}
