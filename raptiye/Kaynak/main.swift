import AppKit
import Carbon.HIToolbox
import Combine
import Photos
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum Giris {
    static var acik: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } }
    }
}

final class DuvarPaneli: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class ParcaView: NSHostingView<ParcaGorunumu> {
    var ustunde: ((Bool) -> Void)?
    private var bolge: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Uygulama önde değilken de farenin geldiğini bilmek için.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let b = bolge { removeTrackingArea(b) }
        let b = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(b)
        bolge = b
    }

    override func mouseEntered(with e: NSEvent) {
        super.mouseEntered(with: e)
        if e.trackingArea === bolge { ustunde?(true) }
    }

    override func mouseExited(with e: NSEvent) {
        super.mouseExited(with: e)
        if e.trackingArea === bolge { ustunde?(false) }
    }
}

@MainActor
final class Uygulama: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var ortak: Uygulama?

    private let depo = Depo()
    private let durum = DuvarDurumu()
    private var paneller: [UUID: DuvarPaneli] = [:]
    private var anaPencere: NSWindow?
    private var gizli = false
    /// Albümü değiştirilecek kart. Boşsa yenisi asılır.
    private var albumKarti: UUID?
    private var bagli = Set<AnyCancellable>()
    private var kisayollar: [EventHotKeyRef?] = [nil, nil, nil]
    private var izleyici: Any?
    private var guncelleyici: Guncelleyici?

    // Duvar kâğıdının ve masaüstü simgelerinin üstünde, bütün pencerelerin altında.
    private static let duvarKati = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.ortak = self
        durum.notEkle = { [weak self] in self?.notEkle() }
        durum.fotoEkle = { [weak self] in self?.fotoSec() }
        durum.planEkle = { [weak self] in self?.planEkle() }
        durum.albumSec = { [weak self] id in self?.albumSec(id) }
        durum.panelAc = { [weak self] in self?.anaPencereyiAc() }
        durum.pencereAyarla = { [weak self] id in self?.yerlestir(id) }

        depo.$parcalar.receive(on: DispatchQueue.main).sink { [weak self] p in self?.esitle(p) }.store(in: &bagli)
        durum.$duzenlenen.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] id in self?.yazmaDegisti(id) }.store(in: &bagli)
        NotificationCenter.default.addObserver(self, selector: #selector(ekranDegisti),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        izleyici = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] o in
            guard let self, self.durum.duzenlenen != nil, o.window is DuvarPaneli else { return o }
            return self.tus(o) ? nil : o
        }
        kisayolKur()
        // Gece yarısı, Mac uykudaysa uyanınca gelir.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.depo.planYenile() }
        }

        let g = Guncelleyici(klasor: "raptiye") { [weak self] in self?.durum.duzenlenen == nil && self?.anaPencere == nil }
        g.basla()
        guncelleyici = g
        if depo.parcalar.isEmpty { anaPencereyiAc() }
    }

    func applicationWillTerminate(_ n: Notification) { depo.diskeYaz() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { anaPencereyiAc(); return false }

    // MARK: Duvar

    private func esitle(_ p: [Parca]) {
        let idler = Set(p.map(\.id))
        for (id, w) in paneller where !idler.contains(id) {
            w.delegate = nil
            w.orderOut(nil)
            paneller[id] = nil
            durum.okuyucuSil(id)
        }
        for x in p {
            if paneller[x.id] == nil { panelKur(x) } else { yerlestir(x.id) }
        }
    }

    private func panelKur(_ p: Parca) {
        let w = DuvarPaneli(contentRect: p.pencere, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.becomesKeyOnlyIfNeeded = true
        w.level = Self.duvarKati
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.delegate = self
        let v = ParcaView(rootView: ParcaGorunumu(id: p.id, depo: depo, durum: durum))
        v.sizingOptions = []
        let id = p.id
        v.ustunde = { [weak self] u in
            guard let self else { return }
            if u { self.durum.ustunde = id } else if self.durum.ustunde == id { self.durum.ustunde = nil }
            // Kol sürüklenirken fare dışarı taşarsa kapanmaz.
            if !u, self.durum.ayarlanan == id, NSEvent.pressedMouseButtons == 0 { self.durum.ayarlanan = nil }
        }
        w.contentView = v
        paneller[p.id] = w
        ekranaAl(p.id)
        yerlestir(p.id)
        if !gizli { w.orderFrontRegardless() }
    }

    private func yerlestir(_ id: UUID) {
        guard let p = depo.al(id), let w = paneller[id], w.frame != p.pencere else { return }
        w.setFrame(p.pencere, display: true)
    }

    /// Ekran çıkarılınca dışarıda kalan parçayı ana ekrana geri getirir.
    private func ekranaAl(_ id: UUID) {
        guard let p = depo.al(id), let e = NSScreen.screens.first?.visibleFrame else { return }
        let orta = NSPoint(x: p.x + p.en / 2, y: p.y + p.boy / 2)
        guard !NSScreen.screens.contains(where: { $0.frame.contains(orta) }) else { return }
        depo.degistir(id) {
            $0.x = e.midX - $0.en / 2
            $0.y = e.midY - $0.boy / 2
        }
    }

    @objc private func ekranDegisti() { for id in paneller.keys { ekranaAl(id); yerlestir(id) } }

    private func gizle(_ g: Bool) {
        gizli = g
        for w in paneller.values { if g { w.orderOut(nil) } else { w.orderFrontRegardless() } }
    }

    // MARK: Ekleme

    private func notEkle() {
        let id = depo.ekle(Parca())
        // Panel kurulduktan sonra yazmaya geçer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated { self?.durum.duzenlenen = id }
        }
    }

    /// Tek plan kartı olur, varsa o açılır.
    private func planEkle() {
        let id = depo.parcalar.first { $0.plan != nil }?.id
            ?? depo.ekle(Parca(en: 270, boy: 230, plan: [], planGunu: Parca.gun()))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated { self?.durum.duzenlenen = id }
        }
    }

    private func albumSec(_ id: UUID?) {
        albumKarti = id
        NSApp.activate(ignoringOtherApps: true)
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            // Sağ tık menüsü kapandıktan sonra açılsın.
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.albumMenusu() } }
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] s in
                guard s == .authorized || s == .limited else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.albumMenusu() } }
            }
        default:
            if let u = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Photos") { NSWorkspace.shared.open(u) }
        }
    }

    private func albumMenusu() {
        // İzin sonradan verildiyse duvardaki kart yeni albüm seçmeden devam eder.
        if let k = albumKarti, let p = depo.al(k), let a = p.album, durum.okuyucu(k, depo).resim == nil {
            durum.okuyucu(k, depo).basla(a, p.albumFoto)
            if durum.okuyucu(k, depo).uyari == nil { return }
        }
        let m = NSMenu()
        m.autoenablesItems = false
        for a in AlbumOkuyucu.albumler() {
            let i = NSMenuItem(title: a.ad, action: #selector(albumSecildi(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = a.id
            m.addItem(i)
        }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func albumSecildi(_ i: NSMenuItem) {
        guard let a = i.representedObject as? String else { return }
        if let k = albumKarti {
            depo.degistir(k) { $0.album = a; $0.albumFoto = nil }
            return
        }
        // Apple'ın büyük fotoğraf widget'ıyla aynı yer ve boyda başlar.
        let e = (NSScreen.screens.first ?? NSScreen.main)?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let boy = (Double(e.width) * 0.2046).rounded()
        let id = depo.ekle(Parca(en: boy, boy: boy, album: a))
        let x = (Double(e.minX) + Double(e.width) * 0.0095).rounded()
        let y = (Double(e.maxY) - Double(e.height) * 0.0437 - boy).rounded()
        depo.degistir(id) {
            $0.aci = 0
            $0.x = x
            $0.y = y
        }
    }

    private func fotoSec() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = true
        p.prompt = "Pin"
        NSApp.activate(ignoringOtherApps: true)
        p.begin { [weak self] c in
            MainActor.assumeIsolated {
                guard c == .OK else { return }
                for u in p.urls { if let d = try? Data(contentsOf: u) { self?.depo.fotoEkle(d) } }
            }
        }
    }

    // MARK: Yazma

    private func yazmaDegisti(_ id: UUID?) {
        for (k, w) in paneller {
            // Yazarken not her şeyin önüne gelir, bitince duvara döner.
            w.level = k == id ? .floating : Self.duvarKati
            w.becomesKeyOnlyIfNeeded = k != id
        }
        if let id, let w = paneller[id] {
            w.makeKeyAndOrderFront(nil)
        } else {
            // Son yazılan madde eklendikten sonra boş kalanları temizler.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                MainActor.assumeIsolated { if self?.durum.duzenlenen == nil { self?.depo.boslariAt() } }
            }
        }
    }

    func windowDidResignKey(_ n: Notification) {
        guard let w = n.object as? DuvarPaneli, let id = durum.duzenlenen, paneller[id] === w else { return }
        durum.duzenlenen = nil
    }

    private func tus(_ o: NSEvent) -> Bool {
        if Int(o.keyCode) == kVK_Escape { durum.duzenlenen = nil; return true }
        guard o.modifierFlags.contains(.command) else { return false }
        // Menü çubuğu olmadığı için metin kısayolları elle iletilir.
        switch o.charactersIgnoringModifiers?.lowercased() {
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        case "z": return NSApp.sendAction(Selector((o.modifierFlags.contains(.shift) ? "redo:" : "undo:")), to: nil, from: nil)
        default: return false
        }
    }

    // MARK: Kısayollar

    private func kisayolKur() {
        var tur = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, olay, _ in
            var k = EventHotKeyID()
            GetEventParameter(olay, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &k)
            let no = k.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { 
                    switch no {
                    case 1: Uygulama.ortak?.notEkle()
                    case 2: Uygulama.ortak?.fotoSec()
                    default: Uygulama.ortak?.planEkle()
                    }
                }
            }
            return noErr
        }, 1, &tur, nil, nil)
        for (i, t) in [kVK_ANSI_N, kVK_ANSI_P, kVK_ANSI_L].enumerated() {
            let kimlik = EventHotKeyID(signature: OSType(0x52415054), id: UInt32(i + 1))
            RegisterEventHotKey(UInt32(t), UInt32(controlKey | cmdKey), kimlik, GetApplicationEventTarget(), 0, &kisayollar[i])
        }
    }

    // MARK: Pencere

    private func anaPencereyiAc() {
        if anaPencere == nil {
            let g = AnaPanel(depo: depo, durum: durum) { [weak self] g in self?.gizle(g) }
            let w = NSWindow(contentViewController: NSHostingController(rootView: g))
            w.title = "Raptiye"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            anaPencere = w
        }
        NSApp.activate(ignoringOtherApps: true)
        anaPencere?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        guard (n.object as? NSWindow) === anaPencere else { return }
        anaPencere = nil
        if gizli { gizle(false) }
    }
}

MainActor.assumeIsolated {
    let uygulama = NSApplication.shared
    let temsilci = Uygulama()
    uygulama.delegate = temsilci
    uygulama.setActivationPolicy(.accessory)
    withExtendedLifetime(temsilci) { uygulama.run() }
}
