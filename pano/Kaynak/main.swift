import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum Kisayol: String, CaseIterable {
    case cmdShiftV, ctrlCmdV, optV

    var ad: String {
        switch self {
        case .cmdShiftV: return "⌘⇧V"
        case .ctrlCmdV: return "⌃⌘V"
        case .optV: return "⌥V"
        }
    }

    var tuslar: UInt32 {
        switch self {
        case .cmdShiftV: return UInt32(cmdKey | shiftKey)
        case .ctrlCmdV: return UInt32(controlKey | cmdKey)
        case .optV: return UInt32(optionKey)
        }
    }
}

enum Giris {
    static var acik: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } }
    }
}

enum Yapistirici {
    static var izinVar: Bool { AXIsProcessTrusted() }

    static func izinIste() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// macOS 27.3'ten beri uygulamalar izin penceresi açamıyor. İstek Pano'yu "Son İsteyenler"e düşürür, gerisi elle yapılır.
    static func izinSayfasi() {
        izinIste()
        if let u = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(u) }
    }

    static var izinYolu: String {
        if #available(macOS 27.3, *) { return "Sistem ve Uygulama Korumasını Geçersiz Kıl, +, Pano" }
        return "Gizlilik ve Güvenlik, Erişilebilirlik, Pano"
    }

    /// Öndeki uygulamaya ⌘V gönderir.
    static func gonder() {
        let k = CGEventSource(stateID: .combinedSessionState)
        for bas in [true, false] {
            let e = CGEvent(keyboardEventSource: k, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: bas)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
}

/// Pencerenin boş yerinden tutup taşımak için.
final class TasimaNSView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
}

struct TasimaAlani: NSViewRepresentable {
    func makeNSView(context: Context) -> TasimaNSView { TasimaNSView(frame: .zero) }
    func updateNSView(_ v: TasimaNSView, context: Context) {}
}

final class PanoPaneli: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class Uygulama: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var ortak: Uygulama?

    private let depo = Depo()
    private let durum = PanoDurumu()
    private var panel: PanoPaneli!
    private var kisayolRef: EventHotKeyRef?
    private var ekKisayollar: [EventHotKeyRef?] = [nil, nil]
    private var yakalama: Yakalama?
    private var izleyici: Any?
    private var guncelleyici: Guncelleyici?

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.ortak = self
        // Uygulamayı öne almadan klavye alır: yapıştırılacak pencere arkada etkin kalır.
        panel = PanoPaneli(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        let v = NSHostingView(rootView: PanoGorunumu(depo: depo, durum: durum))
        v.sizingOptions = []
        panel.contentView = v

        durum.yapistir = { [weak self] k in self?.sec(k, yapistir: true) }
        durum.kisayolDegisti = { [weak self] in self?.kisayolKur() }
        izleyici = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] o in
            guard let self, o.window === self.panel else { return o }
            return self.tus(o) ? nil : o
        }

        var tur = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, olay, _ in
            var k = EventHotKeyID()
            GetEventParameter(olay, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &k)
            let no = k.id
            DispatchQueue.main.async { MainActor.assumeIsolated { Uygulama.ortak?.kisayol(no) } }
            return noErr
        }, 1, &tur, nil, nil)
        kisayolKur()
        for (i, t) in [kVK_ANSI_K, kVK_ANSI_T].enumerated() {
            let kimlik = EventHotKeyID(signature: OSType(0x50414E4F), id: UInt32(i + 2))
            RegisterEventHotKey(UInt32(t), UInt32(controlKey | cmdKey), kimlik, GetApplicationEventTarget(), 0, &ekKisayollar[i])
        }
        let y = Yakalama(depo: depo)
        yakalama = y
        durum.ceviriHazirla = { [weak self] in self?.kapat(); self?.yakalama?.ceviriPenceresi() }
        durum.ekranOku = { [weak self] in self?.kapat(); self?.yakalama?.ekranOku() }
        depo.basla()

        let g = Guncelleyici(klasor: "pano") { [weak self] in !(self?.panel.isVisible ?? true) }
        g.basla()
        guncelleyici = g

        // İlk açılışta kendini gösterir ki çalıştığı belli olsun.
        if !UserDefaults.standard.bool(forKey: "tanitildi") {
            UserDefaults.standard.set(true, forKey: "tanitildi")
            ac()
        }
    }

    func applicationWillTerminate(_ n: Notification) { depo.diskeYaz() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { ac(); return false }

    private func kisayolKur() {
        if let r = kisayolRef { UnregisterEventHotKey(r); kisayolRef = nil }
        let kimlik = EventHotKeyID(signature: OSType(0x50414E4F), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_V), durum.kisayol.tuslar, kimlik, GetApplicationEventTarget(), 0, &kisayolRef)
    }

    // MARK: Aç, kapat

    fileprivate func kisayol(_ no: UInt32) {
        switch no {
        case 2: yakalama?.kelime()
        case 3: yakalama?.ekranOku()
        default: acKapa()
        }
    }

    func acKapa() { if panel.isVisible { kapat() } else { ac() } }

    private func ac() {
        durum.ara = ""
        durum.suzgec = .hepsi
        durum.secili = 0
        durum.izinYok = !Yapistirici.izinVar
        let f = NSEvent.mouseLocation
        if let e = NSScreen.screens.first(where: { $0.frame.contains(f) }) ?? NSScreen.main {
            let g = e.visibleFrame
            // Her açılışta ortada başlar, açıkken istenen yere sürüklenebilir.
            panel.setFrameOrigin(NSPoint(x: (g.midX - 380).rounded(), y: (g.midY - 240).rounded()))
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.1
            panel.animator().alphaValue = 1
        }
        durum.acilis += 1
    }

    private func kapat() {
        durum.adOdakta = false
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ n: Notification) {
        // Dışarı tıklayınca kapanır.
        if panel.isVisible { kapat() }
    }

    // MARK: Klavye

    private func tus(_ o: NSEvent) -> Bool {
        let cmd = o.modifierFlags.contains(.command)
        if Int(o.keyCode) == kVK_Escape {
            if durum.ara.isEmpty || durum.adOdakta { kapat() } else { durum.ara = "" }
            return true
        }
        // Ad yazılırken tuşlar o kutuya gider.
        if durum.adOdakta { return false }
        let l = durum.liste(depo.kayitlar)
        let k = l.indices.contains(durum.secili) ? l[durum.secili] : nil
        switch Int(o.keyCode) {
        case kVK_DownArrow: durum.secili = max(0, min(l.count - 1, durum.secili + 1)); return true
        case kVK_UpArrow: durum.secili = max(0, durum.secili - 1); return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let k { sec(k, yapistir: !cmd) }
            return true
        case kVK_Tab:
            let h = Suzgec.allCases
            let i = h.firstIndex(of: durum.suzgec) ?? 0
            durum.suzgec = h[(i + (o.modifierFlags.contains(.shift) ? h.count - 1 : 1)) % h.count]
            return true
        case kVK_Delete where cmd:
            if let k {
                depo.sil(k.id)
                durum.secili = max(0, min(durum.secili, l.count - 2))
            }
            return true
        default: break
        }
        guard cmd, let c = o.charactersIgnoringModifiers?.lowercased() else { return false }
        if c == "p" { if let k { depo.sabitle(k.id) }; return true }
        if let n = Int(c), (1...9).contains(n) {
            if l.indices.contains(n - 1) { sec(l[n - 1], yapistir: true) }
            return true
        }
        // Menü çubuğu olmadığı için metin kısayolları elle iletilir.
        switch c {
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        default: return false
        }
    }

    private func sec(_ k: Kayit, yapistir: Bool) {
        depo.panoyaKoy(k)
        kapat()
        guard yapistir, Yapistirici.izinVar else { return }
        // Klavye odağı alttaki pencereye dönsün diye bir an bekler.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Yapistirici.gonder() }
    }
}

MainActor.assumeIsolated {
    let uygulama = NSApplication.shared
    let temsilci = Uygulama()
    uygulama.delegate = temsilci
    uygulama.setActivationPolicy(.accessory)
    withExtendedLifetime(temsilci) { uygulama.run() }
}
