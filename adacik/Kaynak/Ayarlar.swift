import AppKit
import ServiceManagement
import SwiftUI

/// Ayar penceresi. Açıkken adacık da açık kalır, seçilen renk anında orada görünür.
struct Ayarlar: View {
    @ObservedObject var durum: Durum
    @ObservedObject var calan: Calan
    @ObservedObject var skor: Skor
    @ObservedObject var sayac: Sayac
    @ObservedObject var kelime: KelimeSor
    @Yerel private var oto = Guncelleyici.acikMi
    @Yerel private var sekme = 0
    @Yerel private var kelimeNotu = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $sekme) {
                Text("Features").tag(0)
                Text("Colors").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if sekme == 0 { ozellikler } else { renkler }
        }
        .padding(20)
        .frame(width: 350)
        .fixedSize()
    }

    @ViewBuilder private var renkler: some View {
        Group {
            if let h = calan.hata {
                Text(h).foregroundStyle(.red)
            } else if calan.parca == nil {
                Text("Play a song to preview the colors live.").foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("All at once").font(.headline)
                HStack(spacing: 8) {
                    ForEach(Palet.hazir) { h in
                        Button { durum.hepsiniBoya(h.renk) } label: {
                            Circle().fill(Color(nsColor: h.renk)).frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                                .overlay {
                                    if secili(h.renk) { Circle().strokeBorder(.primary, lineWidth: 2).padding(-4) }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(h.ad)
                        .accessibilityLabel(h.ad)
                    }
                }
                Text("Tints everything except the background with this color.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("One by one").font(.headline)
                ForEach(Oge.allCases, id: \.self) { o in
                    ColorPicker(selection: bag(o), supportsOpacity: false) {
                        Text(o.ad).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Toggle("Frosted glass background", isOn: $durum.cam)
            }

            Divider()

            Picker("Accent color", selection: $durum.kaynak) {
                ForEach(Kaynak.allCases, id: \.self) { Text($0.ad).tag($0) }
            }
            Button("Reset to black and purple") {
                durum.sec(.zemin, .black)
                durum.cam = false
                durum.hepsiniBoya(Palet.mor)
            }
        }
    }

    @ViewBuilder private var calismaAyarlari: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Focus timer (⌃⌘A to start)", isOn: $durum.sayacAcik)
                .onChange(of: durum.sayacAcik) { _, a in if !a { sayac.dur() } }
            if durum.sayacAcik {
                Picker("Length", selection: $sayac.calismaDk) {
                    Text("25 min, 5 min break").tag(25)
                    Text("50 min, 10 min break").tag(50)
                    Text("90 min, 15 min break").tag(90)
                }
                HStack {
                    TextField("Countdown, e.g. exam name", text: $sayac.hedefAd)
                    DatePicker("", selection: $sayac.hedefTarih, displayedComponents: .date).labelsHidden()
                }
                Toggle("Play a sound when time is up", isOn: $sayac.sesli)
            }
        }
    }

    @ViewBuilder private var kelimeAyarlari: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Quiz me on words from Pano", isOn: $kelime.acik)
            if kelime.acik {
                HStack {
                    Picker("How often", selection: $kelime.aralik) {
                        Text("Every 15 minutes").tag(15)
                        Text("Every 30 minutes").tag(30)
                        Text("Every hour").tag(60)
                    }
                    Button("Ask now") { kelimeNotu = kelime.sor(hemen: true) ? "" : "Add a word to Pano first: select it, then ⌃⌘K." }
                }
                if !kelimeNotu.isEmpty { Text(kelimeNotu).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var ozellikler: some View {
        Group {
            calismaAyarlari
            Divider()
            kelimeAyarlari
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Toggle("Live scores: Arsenal and Fenerbahçe", isOn: $durum.skorAcik)
                    Spacer()
                    Button("Try it") { skor.dene() }
                }
                if durum.skorAcik, let s = skor.siradaki {
                    Text("Next: \(s)").font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Volume and battery indicator", isOn: $durum.sistemAcik)
                if durum.sistemAcik {
                    Toggle("Hide the macOS volume popup", isOn: $durum.macosSesGizle)
                    if durum.macosSesGizle && !durum.sesIzni {
                        Button("Allow Access…") { SesTuslari.izinIste() }
                        Text("System & App Protection Override > + > Adacık > Override System Protections. Then quit and reopen Adacık.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Toggle("Show volume changes when expanded", isOn: $durum.sesAcik)
            Toggle("File shelf", isOn: $durum.rafAcik)
            Toggle("Open at login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { ac in
                    if ac { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    durum.objectWillChange.send()
                }))

            Toggle("Update automatically (version \(Guncelleyici.surum))", isOn: $oto)
                .onChange(of: oto) { _, y in Guncelleyici.acikMi = y }

            HStack {
                GuncelleDugmesi()
                Spacer()
                Button("Quit Adacık") { NSApp.terminate(nil) }
            }
        }
    }

    private func secili(_ c: NSColor) -> Bool {
        durum.kaynak == .sabit && durum.secilen[.cizgi].onaltilik == c.onaltilik
    }

    private func bag(_ o: Oge) -> Binding<Color> {
        Binding(get: { Color(nsColor: durum.secilen[o]) }, set: { durum.sec(o, NSColor($0)) })
    }
}
