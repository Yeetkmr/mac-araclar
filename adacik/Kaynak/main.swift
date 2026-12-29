import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

final class AdacikPaneli: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // macOS pencereyi menü çubuğunun altına itmesin.
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class IlkTikView: NSHostingView<Adacik> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Uygulama: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static weak var ortak: Uygulama?
    private static let normalDavranis: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    /// Adacık şu an tam ekran bir uygulamanın üstünde açıldı.
    private var tamUstte = false
    /// İmleçle çağrıldı, imleç gidince kapanacak.
    private var cagriAcik = false
    private var kenarda = false
    private var tamZamanlayici: Timer?
    private var tamDisari: Date?

    private let calan = Calan()
    private let sayac = Sayac()
    private let kelime = KelimeSor()
    private let sistem = Sistem()
    private lazy var tamEkran = TamEkran(durum: durum)
    private var bilgiIsi: DispatchWorkItem?
    private var sesIsi: DispatchWorkItem?
    private var parlaIsi: DispatchWorkItem?
    private var sayacKisayolu: EventHotKeyRef?
    private let durum = Durum()
    private let raf = Raf()
    private let skor = Skor()
    private var guncelleyici: Guncelleyici?
    /// İçeriğin o an bulunduğu pencere: normalde anaPanel, tam ekranda tamPanel.
    private var panel: AdacikPaneli!
    /// Hiç gizlenmez. macOS 27, gizlenip başka alanda yeniden açılan pencereyi o alana almıyor.
    private var anaPanel: AdacikPaneli!
    private var tamPanel: AdacikPaneli!
    private let menu = NSMenu()
    private var ayarPenceresi: NSWindow?
    private var bagli = Set<AnyCancellable>()
    private var izleyiciler: [Any] = []

    private var fareZamanlayici: Timer?
    private var iceride = false
    private var kapamaIsi: DispatchWorkItem?
    private var gizlemeIsi: DispatchWorkItem?

    private var kaydirma: CGFloat = 0
    private var kaydirildi = false
    private var panoSayisi = NSPasteboard(name: .drag).changeCount
    private var suruklemeZamanlayici: Timer?

    private var duvarRengi: NSColor?
    private var duvarAdresi: URL?

    // MARK: Açılış

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.ortak = self
        // Tam ekran uygulamalarda, imleç üst ortaya götürülmedikçe görünmez.
        anaPanel = Self.panelKur(Self.normalDavranis)
        tamPanel = Self.panelKur(TamEkran.davranis)
        panel = anaPanel
        TamEkran.anaPencere = anaPanel
        let icerik = IlkTikView(rootView: Adacik(calan: calan, durum: durum, raf: raf, skor: skor, sayac: sayac, kelime: kelime))
        icerik.sizingOptions = []
        icerik.safeAreaRegions = []
        let kap = BirakmaView(frame: NSRect(origin: .zero, size: Durum.pencere))
        icerik.frame = kap.bounds
        icerik.autoresizingMask = [.width, .height]
        kap.addSubview(icerik)
        kap.uygunMu = { [weak self] p in
            guard let self, self.durum.surukleniyor else { return false }
            return self.alan.contains(self.panel.convertPoint(toScreen: p))
        }
        kap.ustunde = { [weak self] u in
            guard let self, self.durum.hedef != u else { return }
            self.durum.hedef = u
        }
        kap.birakildi = { [weak self] u in
            self?.raf.ekle(u)
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        panel.contentView = kap

        menu.delegate = self
        durum.ayarAc = { [weak self] in self?.renkleriAc() }
        durum.kapat = { [weak self] in self?.ac(false) }

        yerlestir()
        NotificationCenter.default.addObserver(self, selector: #selector(yerlestir),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(alanDegisti),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        calan.$parca.map { p in (p != nil, p?.caliyor ?? false) }
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] d in self?.muzikDegisti(mevcut: d.0, caliyor: d.1) }
            .store(in: &bagli)
        raf.$dosyalar.map { !$0.isEmpty }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] dolu in
                guard let self, self.durum.rafDolu != dolu else { return }
                withAnimation(Durum.acilma) {
                    self.durum.rafDolu = dolu
                    if !self.durum.ortaVar { self.durum.acik = false }
                }
                self.gosterGuncelle()
            }
            .store(in: &bagli)
        durum.$acik.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] a in self?.calan.acikDegisti(a) }.store(in: &bagli)
        skor.$canli.map { Self.skorEnleri($0) }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] en in
                guard let self else { return }
                withAnimation(Durum.acilma) {
                    self.durum.solEn = en[0]
                    self.durum.sagEn = en[1]
                }
                self.gosterGuncelle()
            }
            .store(in: &bagli)
        skor.acikMi = { [weak self] in self?.durum.skorAcik ?? false }
        skor.hatirlat = { [weak self] s in self?.bilgiGoster(Bilgi(simge: "soccerball", yazi: s, oran: nil), 10) }
        skor.basla()
        ekleriKur()
        raf.suruklemeBitti = { [weak self] in
            guard let self else { return }
            self.panoSayisi = NSPasteboard(name: .drag).changeCount
            self.fareBak()
        }
        calan.$kapakRengi.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.renkGuncelle() }.store(in: &bagli)

        durum.degisti = { [weak self] in
            // Değer yayımlandıktan sonra çalışsın.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.duvarOku(); self?.renkGuncelle() } }
        }
        fareIzle()
        duvarOku()
        renkGuncelle()
        calan.basla()
        let g = Guncelleyici(klasor: "adacik") { [weak self] in
            // Raftaki dosyalar kapanınca unutulur, o yüzden raf boşalana kadar beklenir.
            guard let self else { return false }
            return !self.durum.acik && !self.durum.rafDolu && self.sayac.evre == .kapali && self.kelime.soru == nil && !self.durum.skorVar && self.ayarPenceresi == nil
        }
        g.basla()
        guncelleyici = g
    }

    private static func panelKur(_ d: NSWindow.CollectionBehavior) -> AdacikPaneli {
        let p = AdacikPaneli(contentRect: NSRect(origin: .zero, size: Durum.pencere),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.collectionBehavior = d
        p.ignoresMouseEvents = true
        p.acceptsMouseMovedEvents = true
        return p
    }

    /// Adacığın içeriğini öbür pencereye taşır.
    private func panelGec(_ yeni: AdacikPaneli) {
        guard yeni !== panel, let v = panel.contentView else { return }
        let eski: AdacikPaneli = panel
        eski.ignoresMouseEvents = true
        eski.contentView = NSView(frame: v.frame)
        yeni.setFrame(eski.frame, display: false)
        yeni.contentView = v
        yeni.ignoresMouseEvents = true
        iceride = false
        fareZamanlayici?.invalidate()
        fareZamanlayici = nil
        panel = yeni
    }

    func applicationWillTerminate(_ n: Notification) {
        sayac.kaydet()
        calan.kapat()
    }

    // MARK: Sayaç, kelime, ses ve şarj

    private func ekleriKur() {
        sayac.$evre.map { $0 != .kapali }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.ortaDegistir { $0.sayacVar = v } }.store(in: &bagli)
        sayac.bitti = { [weak self] e in
            guard let self else { return }
            self.bilgiGoster(e == .calisma
                ? Bilgi(simge: "cup.and.saucer.fill", yazi: "Break time, \(self.sayac.molaDk) min", oran: nil)
                : Bilgi(simge: "book.fill", yazi: "Break's over, click to start", oran: nil), 12)
            self.parlat()
        }
        kelime.$soru.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.ortaDegistir { $0.kelimeVar = v } }.store(in: &bagli)
        kelime.uygunMu = { [weak self] in
            guard let self, !self.durum.acik, self.sayac.evre != .calisma else { return false }
            // Bilgisayar başında kimse yoksa boşuna sormaz.
            let bos = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
            let tus = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            return min(bos, tus) < 60
        }
        kelime.basla()
        sistem.goster = { [weak self] b in
            guard let self, self.durum.sistemAcik else { return }
            if b.sesMi, self.durum.acik {
                self.sesSatiriAc(b.sure)
                return
            }
            // Tam ekranda adacık gizli olduğu için ayrı pencerede çıkar.
            if b.tamEkran, !self.tamUstte, let e = self.ekran, TamEkran.suAnMi(e) { self.tamEkran.goster(b, e) } else { self.bilgiGoster(b, b.sure) }
        }
        sistem.tuslarBizde = { [weak self] in
            guard let d = self?.durum else { return false }
            return d.sistemAcik && d.macosSesGizle && d.sesIzni
        }
        sistem.sesDegisti = { [weak self] s in if self?.durum.ses != s { self?.durum.ses = s } }
        sistem.tuslar.durumDegisti = { [weak self] v in self?.durum.sesIzni = v }
        sistem.basla()
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sayac.gunDenetle() }
        }

        // ⌃⌘A sayacı başlatır ya da duraklatır. Müzik yokken adacık görünmediği için gerekli.
        var tur = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { Uygulama.ortak?.sayacKisayoluBasildi() } }
            return noErr
        }, 1, &tur, nil, nil)
        let kimlik = EventHotKeyID(signature: OSType(0x41444143), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(controlKey | cmdKey), kimlik, GetApplicationEventTarget(), 0, &sayacKisayolu)
    }

    fileprivate func sayacKisayoluBasildi() { if durum.sayacAcik { sayac.bas() } }

    /// Ortadaki içeriklerden biri gelir ya da gider. Geriye bir şey kalmadıysa adacık önce kapanır.
    private func ortaDegistir(_ f: @escaping (Durum) -> Void) {
        withAnimation(Durum.acilma) {
            f(durum)
            if !durum.ortaVar { durum.acik = false }
        }
        gosterGuncelle()
    }

    private func bilgiGoster(_ b: Bilgi, _ sure: Double) {
        guard !durum.surukleniyor, !durum.acik || sure > 5 else { return }
        // Hatırlatma ekrandayken ses ayarı onu silmesin.
        if sure < 5, let i = bilgiIsi, !i.isCancelled, let e = durum.bilgi, e.oran == nil, b.oran != nil { return }
        bilgiIsi?.cancel()
        if durum.bilgi == nil { ortaDegistir { $0.bilgi = b } } else { durum.bilgi = b }
        bilgiKapat(sure)
    }

    /// Açık adacığı aşağı uzatıp sesi gösterir, tuşlara basılmayınca toplanır.
    private func sesSatiriAc(_ sure: Double) {
        guard durum.sesAcik, !durum.surukleniyor else { return }
        sesIsi?.cancel()
        if !durum.sesGorunur { withAnimation(Durum.acilma) { durum.sesGorunur = true } }
        let i = DispatchWorkItem { [weak self] in withAnimation(Durum.kapanma) { self?.durum.sesGorunur = false } }
        sesIsi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + sure, execute: i)
    }

    private func bilgiKapat(_ sure: Double) {
        let i = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Kullanıcı adacığın içindeyse altından çekilmez.
            if self.iceride && self.durum.acik { self.bilgiKapat(1); return }
            self.ortaDegistir { $0.bilgi = nil }
        }
        bilgiIsi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + sure, execute: i)
    }

    private func parlat() {
        parlaIsi?.cancel()
        withAnimation(.easeInOut(duration: 0.6).repeatCount(5, autoreverses: true)) { durum.parla = true }
        let i = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.6)) { self?.durum.parla = false } }
        parlaIsi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: i)
    }

    /// Her maçın yanda kaplayacağı yer.
    private static func skorEnleri(_ l: [CanliMac]) -> [CGFloat] {
        func en(_ m: CanliMac?) -> CGFloat {
            guard let m else { return 0 }
            return SkorGorunumu.en + (m.gol == nil ? 0 : SkorGorunumu.golEn)
        }
        return [en(l.first { !$0.sag }), en(l.first { $0.sag })]
    }

    /// Müzik yokken adacık görünmez. Uygulama yeniden açılınca ayarlar gelir, böylece hep ulaşılabilir kalır.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        renkleriAc()
        return false
    }

    // MARK: Yer ve görünürlük

    private var ekran: NSScreen? { NSScreen.screens.first }

    @objc private func yerlestir() {
        guard let e = ekran else { return }
        let bar = e.frame.maxY - e.visibleFrame.maxY
        durum.barBoyu = bar > 10 ? bar : 24
        let b = Durum.pencere
        let r = NSRect(x: (e.frame.midX - b.width / 2).rounded(), y: e.frame.maxY - b.height, width: b.width, height: b.height)
        anaPanel.setFrame(r, display: true)
        tamPanel.setFrame(r, display: true)
        anaPanel.orderFrontRegardless()
    }

    @objc private func alanDegisti() {
        // Tam ekrandan çıkıldıysa içerik asıl pencereye hemen dönsün.
        if tamUstte { tamKapat() }
        duvarOku()
    }

    /// Müzik kapanınca hemen, duraklatılınca bir süre sonra kaybolur.
    private func muzikDegisti(mevcut: Bool, caliyor: Bool) {
        gizlemeIsi?.cancel()
        gizlemeIsi = nil
        if mevcut && caliyor { muzikAyarla(true); return }
        guard durum.muzikVar else { return }
        let i = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.iceride && mevcut { self.muzikDegisti(mevcut: mevcut, caliyor: caliyor) } else { self.muzikAyarla(false) }
        }
        gizlemeIsi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + (mevcut ? 120 : 0.8), execute: i)
    }

    private func muzikAyarla(_ v: Bool) {
        if durum.muzikVar != v {
            // Son iş müzikse önce adacık kapanır, içi boş kutuya dönüşmez.
            if v || durum.rafGorunur || durum.skorVar || durum.sayacVar || durum.kelimeVar || durum.bilgi != nil {
                withAnimation(Durum.acilma) {
                    durum.muzikVar = v
                    if !durum.ortaVar { durum.acik = false }
                }
            } else {
                durum.muzikVar = v
            }
        }
        gosterGuncelle()
    }

    private func gosterGuncelle() { goster(durum.ortaVar || durum.skorVar) }

    private func goster(_ g: Bool) {
        guard g != durum.gorunur else { return }
        if g { panel.orderFrontRegardless() }
        withAnimation(g ? Durum.acilma : Durum.kapanma) {
            durum.gorunur = g
            if !g { durum.acik = false } else if ayarPenceresi != nil && durum.ortaVar { durum.acik = true }
        }
    }

    // MARK: Fare

    /// Adacığın ekrandaki yeri. Çevresindeki saydam bölge tıklamaları alttaki uygulamaya geçirir.
    private var alan: NSRect {
        let b = durum.boyut
        return NSRect(x: panel.frame.midX + durum.kayma - b.width / 2, y: panel.frame.maxY - b.height, width: b.width, height: b.height + 4)
    }

    private func fareIzle() {
        let e: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged]
        if let i = NSEvent.addGlobalMonitorForEvents(matching: e, handler: { [weak self] o in self?.genelOlay(o) }) {
            izleyiciler.append(i)
        }
        if let i = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel, .rightMouseDown, .leftMouseDown], handler: { [weak self] o in
            guard let self else { return o }
            return self.yerelOlay(o)
        }) {
            izleyiciler.append(i)
        }
    }

    private func genelOlay(_ o: NSEvent) {
        switch o.type {
        case .leftMouseDown:
            panoSayisi = NSPasteboard(name: .drag).changeCount
        case .leftMouseDragged:
            suruklemeBak()
        default:
            break
        }
        kenarBak()
        fareBak()
    }

    // MARK: Tam ekran

    /// Üst ortada adacığın durduğu yer.
    private func kenarBolgesi(_ e: NSScreen, _ boy: CGFloat) -> NSRect {
        let en = max(320, durum.boyut.width + 60)
        return NSRect(x: e.frame.midX - en / 2, y: e.frame.maxY - boy, width: en, height: boy + 4)
    }

    /// Adacık gizliyken (tam ekranda ya da gösterecek bir şey yokken) imleç en üst kenara dayanınca gelir.
    private func kenarBak() {
        guard !cagriAcik, let e = ekran else { return }
        let k = kenarBolgesi(e, 3).contains(NSEvent.mouseLocation)
        guard k != kenarda else { return }
        kenarda = k
        guard k, !durum.surukleniyor else { return }
        let tam = TamEkran.suAnMi(e)
        TamEkran.kaydet("imleç kenarda, tam ekran: \(tam), görünür: \(durum.gorunur)")
        guard tam || !durum.gorunur else { return }
        // Geçerken değmesin, kısa bir an durması gerekir.
        DispatchQueue.main.asyncAfter(deadline: .now() + (tam ? 0.12 : 0.25)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.cagriAcik, tam || !self.durum.gorunur,
                      self.kenarBolgesi(e, tam ? 40 : 10).contains(NSEvent.mouseLocation) else { return }
                self.cagir(e, tam)
            }
        }
    }

    private func cagir(_ e: NSScreen, _ tam: Bool) {
        cagriAcik = true
        tamUstte = tam
        tamDisari = nil
        if tam {
            durum.acik = false
            durum.gorunur = false
            panelGec(tamPanel)
            tamPanel.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let t = self?.tamPanel else { return }
                    TamEkran.kaydet("çağrıldı, ekranda: \(TamEkran.ekranda(t))")
                }
            }
        }
        // Pencere yerleştikten sonra yukarıdan insin.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Bir süredir duraklatılmış şarkı varsa o, yoksa bugünkü çalışma görünür.
                if !self.durum.muzikVar, self.calan.parca != nil { self.muzikAyarla(true) }
                if !self.durum.ortaVar { self.durum.cagrildi = true }
                self.gosterGuncelle()
            }
        }
        let z = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tamBak(e) } }
        RunLoop.main.add(z, forMode: .common)
        tamZamanlayici = z
    }

    private func tamBak(_ e: NSScreen) {
        fareBak()
        let f = NSEvent.mouseLocation
        let icte = kenarBolgesi(e, 40).contains(f) || alan.insetBy(dx: -16, dy: -16).contains(f)
        if icte || durum.surukle != nil || durum.surukleniyor || ayarPenceresi != nil {
            tamDisari = nil
            return
        }
        let d = tamDisari ?? Date()
        tamDisari = d
        if Date().timeIntervalSince(d) > 0.4 { tamKapat() }
    }

    private func tamKapat() {
        guard cagriAcik, tamZamanlayici != nil else { return }
        tamZamanlayici?.invalidate()
        tamZamanlayici = nil
        // Tam ekranda hep gizlenir, masaüstünde yalnızca gösterecek bir şey yoksa.
        if tamUstte || durum.cagrildi { goster(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.durum.cagrildi = false
                if self.tamUstte {
                    self.panelGec(self.anaPanel)
                    self.tamPanel.orderOut(nil)
                }
                self.tamUstte = false
                self.cagriAcik = false
                self.kenarda = false
                self.muzikDegisti(mevcut: self.calan.parca != nil, caliyor: self.calan.parca?.caliyor ?? false)
                self.gosterGuncelle()
            }
        }
    }

    // MARK: Dosya sürükleme

    private func suruklemeBak() {
        guard durum.rafAcik, !durum.surukleniyor, !raf.kendiSuruklemesi, let e = ekran else { return }
        let f = NSEvent.mouseLocation
        // Önce ucuz denetim: fare ekranın üst ortasında mı?
        guard abs(f.x - e.frame.midX) < 240, f.y > e.frame.maxY - 130, f.y <= e.frame.maxY + 1 else { return }
        let pano = NSPasteboard(name: .drag)
        guard pano.changeCount != panoSayisi, pano.types?.contains(.fileURL) == true else { return }

        kapamaIsi?.cancel()
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        withAnimation(Durum.acilma) {
            durum.surukleniyor = true
            durum.gorunur = true
            durum.acik = true
        }
        let z = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.suruklemeSurer() }
        }
        RunLoop.main.add(z, forMode: .common)
        suruklemeZamanlayici = z
    }

    private func suruklemeSurer() {
        guard let e = ekran else { return }
        let f = NSEvent.mouseLocation
        let birakti = NSEvent.pressedMouseButtons & 1 == 0
        let uzakta = abs(f.x - e.frame.midX) > 290 || f.y < e.frame.maxY - durum.acikBoy - 70
        guard birakti || uzakta else { return }
        suruklemeZamanlayici?.invalidate()
        suruklemeZamanlayici = nil
        // Bırakılan dosyanın rafa yazılması için kısa bir pay.
        DispatchQueue.main.asyncAfter(deadline: .now() + (birakti ? 0.2 : 0)) { [weak self] in
            MainActor.assumeIsolated { self?.suruklemeBitir(birakti) }
        }
    }

    private func suruklemeBitir(_ birakti: Bool) {
        if birakti { panoSayisi = NSPasteboard(name: .drag).changeCount }
        let icte = birakti && !raf.dosyalar.isEmpty && alan.contains(NSEvent.mouseLocation)
        withAnimation(icte ? Durum.acilma : Durum.kapanma) {
            durum.hedef = false
            durum.surukleniyor = false
            durum.rafDolu = !raf.dosyalar.isEmpty
            if !icte && ayarPenceresi == nil { durum.acik = false }
        }
        gosterGuncelle()
        // Fare içerideyse adacık açık kalır, çıkınca kapanır.
        iceride = false
        panel.ignoresMouseEvents = true
        fareBak()
    }

    private func fareBak() {
        if durum.surukleniyor { return }
        // Sürükleme sürerken fare dışarı taşsa da adacık açık kalır.
        if durum.surukle != nil { return }
        let icte = durum.gorunur && alan.contains(NSEvent.mouseLocation)
        guard icte != iceride else { return }
        iceride = icte
        panel.ignoresMouseEvents = !icte
        if icte {
            kapamaIsi?.cancel()
            // Fare adacığın üstündeyken genel izleyici olay almaz, çıkışı bu yakalar.
            fareZamanlayici = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.fareBak() }
            }
        } else {
            fareZamanlayici?.invalidate()
            fareZamanlayici = nil
            let i = DispatchWorkItem { [weak self] in self?.ac(false) }
            kapamaIsi = i
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: i)
        }
    }

    private func ac(_ a: Bool) {
        guard durum.gorunur, a != durum.acik, durum.ortaVar || !a, a || ayarPenceresi == nil else { return }
        withAnimation(a ? Durum.acilma : Durum.kapanma) { durum.acik = a }
    }

    private func yerelOlay(_ o: NSEvent) -> NSEvent? {
        guard o.window === panel else { return o }
        switch o.type {
        case .mouseMoved:
            fareBak()
        case .leftMouseDown:
            // Yalnızca tıklayınca açılır. Basıldığı anda başlar, parmağın kalkmasını beklemez.
            if !durum.acik { ac(true); return nil }
        case .rightMouseDown:
            if let v = panel.contentView { NSMenu.popUpContextMenu(menu, with: o, for: v) }
            return nil
        case .scrollWheel:
            // Rafın üstünde kaydırma dosyalar arasında gezer.
            if durum.acik, durum.rafDolu, Durum.pencere.height - o.locationInWindow.y > durum.rafUst { return o }
            kaydir(o)
            return nil
        default:
            break
        }
        return o
    }

    /// İki parmakla sola kaydırınca sonraki, sağa kaydırınca önceki şarkı. Her harekette bir kez.
    private func kaydir(_ o: NSEvent) {
        guard o.hasPreciseScrollingDeltas, o.momentumPhase.isEmpty else { return }
        if o.phase.contains(.began) { kaydirma = 0; kaydirildi = false }
        guard !kaydirildi, abs(o.scrollingDeltaX) > abs(o.scrollingDeltaY) else { return }
        kaydirma += o.isDirectionInvertedFromDevice ? o.scrollingDeltaX : -o.scrollingDeltaX
        guard abs(kaydirma) > 36 else { return }
        kaydirildi = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if kaydirma < 0 { calan.sonraki() } else { calan.onceki() }
    }

    // MARK: Renk

    private func duvarOku() {
        guard durum.kaynak == .duvar, let e = ekran, let url = NSWorkspace.shared.desktopImageURL(for: e) else { return }
        guard url != duvarAdresi else { return }
        duvarAdresi = url
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Resim.kucult(url, 128).flatMap { Resim.baskinRenk($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.duvarRengi = r
                    self?.renkGuncelle()
                }
            }
        }
    }

    private func renkGuncelle() {
        var p = durum.secilen
        let otomatik: NSColor? = durum.kaynak == .kapak ? calan.kapakRengi : durum.kaynak == .duvar ? duvarRengi : nil
        if let o = otomatik { p = Palet.uret(o, zemin: durum.secilen[.zemin]) }
        guard p != durum.palet else { return }
        withAnimation(.easeOut(duration: 0.25)) { durum.palet = p }
    }

    // MARK: Menü

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        if let h = calan.hata { m.addItem(withTitle: h, action: nil, keyEquivalent: ""); m.addItem(.separator()) }

        m.addItem(oge("Settings…", #selector(renkleriAc), nil, false))
        m.addItem(.separator())
        m.addItem(oge("Open at login", #selector(girisDegistir), nil, SMAppService.mainApp.status == .enabled))
        m.addItem(oge("Quit Adacık", #selector(cik), nil, false))
    }

    private func oge(_ ad: String, _ s: Selector, _ deger: String?, _ secili: Bool) -> NSMenuItem {
        let i = NSMenuItem(title: ad, action: s, keyEquivalent: "")
        i.target = self
        i.representedObject = deger
        i.state = secili ? .on : .off
        return i
    }

    // MARK: Renk penceresi

    @objc private func renkleriAc() {
        if ayarPenceresi == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: Ayarlar(durum: durum, calan: calan, skor: skor, sayac: sayac, kelime: kelime)))
            w.title = "Adacık Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            ayarPenceresi = w
        }
        ac(true)
        NSApp.activate(ignoringOtherApps: true)
        ayarPenceresi?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        guard (n.object as? NSWindow) === ayarPenceresi else { return }
        ayarPenceresi = nil
        NSColorPanel.shared.orderOut(nil)
        if !iceride { ac(false) }
    }

    @objc private func girisDegistir() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    @objc private func cik() { NSApp.terminate(nil) }
}

MainActor.assumeIsolated {
    let uygulama = NSApplication.shared
    let temsilci = Uygulama()
    uygulama.delegate = temsilci
    uygulama.setActivationPolicy(.accessory)
    withExtendedLifetime(temsilci) { uygulama.run() }
}
