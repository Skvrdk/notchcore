import EventKit
import MediaAccessibility
import ServiceManagement
import SwiftUI

/// Every setting lives in UserDefaults under these keys; views use @AppStorage, the rest reads them directly.
/// What asks for a permission of its own or sends a place somewhere, the calendar, the weather and the lock screen, starts switched off.
let defaultSettings: [String: Any] = [
    "extraWidth": 2.0, "extraHeight": 1.0, "outline": false, "pill": true, "screen": "notch", "fullscreen": true,
    "openOnHover": true, "hoverDelay": 0.18, "haptics": true, "swipeTracks": true, "swipeInvert": true,
    "music": true, "musicHidesInFullscreen": true, "peek": true, "stayAwake": true, "extraControls": true, "soundShift": 0.0,
    "liveWave": true, "meters": true, "meterFrame": true, "frameLook": "all", "frameCover": true,
    "wallpaper": true, "wallpaperLook": "wave", "scopeColor": "cover", "lyrics": true, "lyricsWeb": false, "wallTurn": true, "wallPluck": true,
    "wallSketch": true, "wallSketchEvery": 20.0, "wallSketches": Shapes.all.map(\.0).joined(separator: ","),
    "wallCalm": true, "wallCalmFrom": 0.25, "wallCalms": Shapes.calms.map(\.0).joined(separator: ","),
    "wallFormula": true, "wallFormulaTo": 0.7, "wallPlot": true,
    "windowWave": true, "drop": true, "toy": "bolts", "toyTurns": false,
    "acid": !flashesHurt, "acidForce": 0.7, "acidEffects": true, "acidTwins": false, "acidCount": true, "acidFrom": 0.9, "acidGrid": true, "acidBlow": true, "acidNoise": true,
    "acidBolts": 0.3, "acidSides": true, "acidCursor": true, "acidLure": true, "acidPress": true,
    "acidSeal": true, "acidWarp": true, "acidAway": 2.0, "acidNotch": "reactor", "acidLurch": true, "acidBrake": true, "acidMemory": true, "acidWords": Chant.flights.map(\.0).joined(separator: ","), "acidPhrase": true,
    "acidBreak": true, "acidLasts": 1.5, "acidPause": 3.0, "acidParts": Breach.usual,
    "hudVolume": true, "hudBrightness": true, "hudPercent": false,
    "alertBattery": true, "alertDevice": true, "alertDuration": 2.0,
    "calendar": false, "calendarLead": 15.0, "city": "", "lockScreen": false,
    "glow": false, "glowShape": "smooth", "glowStyle": "own", "glowColors": "0A84FF BF5AF2 FF00F1", "glowSpeed": 8.0, "glowWidth": 14.0, "glowMusic": true, "glowForce": 0.5,
]

/// Whoever told macOS to dim flashing lights or to move less gets the effects of hard tracks only by asking for them.
private var flashesHurt: Bool { MADimFlashingLightsEnabled() || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

func setting(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
func number(_ key: String) -> Double { UserDefaults.standard.double(forKey: key) }

private struct OwnColor: Identifiable, Equatable {
    let id = UUID()
    var color: Color
}

struct LoginToggle: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Toggle("Запускать при входе", isOn: $launchAtLogin)
            .onChange(of: launchAtLogin) { _, on in
                guard on != (SMAppService.mainApp.status == .enabled) else { return }
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    loginError = nil
                } catch {
                    loginError = error.localizedDescription
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }
            }
        if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
    }
}

/// macOS reads the language when an app starts, so another one needs a restart.
struct LanguagePicker: View {
    private static var stored: String { // System Settings writes it too, with the region
        let name = (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?.first?.prefix(2) ?? ""
        return ["en", "ru"].contains(name) ? String(name) : ""
    }
    private static let started = stored
    @State private var language = stored

    var body: some View {
        // Both names, so that it can be found in either language.
        Picker(selection: $language) {
            Text("Как в системе").tag("")
            Text(verbatim: "English").tag("en")
            Text(verbatim: "Русский").tag("ru")
        } label: { Text(verbatim: "Язык · Language") }
            .onChange(of: language) { _, new in
                if new.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([new], forKey: "AppleLanguages") }
            }
        if language != Self.started {
            LabeledContent("Сменится после перезапуска.") { Button("Перезапустить", action: Self.restart) }
        }
    }

    private static func restart() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; open \"$1\"", "\(getpid())", Bundle.main.bundlePath]
        guard (try? shell.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

struct SettingsView: View {
    enum Place: String, CaseIterable, Identifiable {
        case general, music, indicators, calendar, lock, strip, walls, windows, hard, glow
        var id: Self { self }
        static let system: [Place] = [.general, .music, .indicators, .calendar, .lock], effects: [Place] = [.strip, .walls, .windows, .hard, .glow]
        var title: String {
            switch self {
            case .general: String(localized: "Основные")
            case .music: String(localized: "Музыка")
            case .indicators: String(localized: "Индикаторы")
            case .calendar: String(localized: "Календарь и погода")
            case .lock: String(localized: "Экран блокировки")
            case .strip: String(localized: "Полоса и рамка")
            case .walls: String(localized: "Обои")
            case .windows: String(localized: "Окна и игрушки")
            case .hard: String(localized: "Жёсткие треки")
            case .glow: String(localized: "Подсветка краёв")
            }
        }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .music: "music.note"
            case .indicators: "speaker.wave.2"
            case .calendar: "calendar"
            case .lock: "lock"
            case .strip: "waveform"
            case .walls: "photo"
            case .windows: "macwindow"
            case .hard: "bolt"
            case .glow: "rectangle.dashed"
            }
        }
    }

    static let size = CGSize(width: 740, height: 580)
    let island: Island
    var requestCalendar: (@escaping (Bool) -> Void) -> Void = { $0(false) }
    @State var place: Place? = .general

    // The values are those of `defaultSettings`, which are registered before any view is made.
    @AppStorage("extraWidth") private var extraWidth = 2.0
    @AppStorage("extraHeight") private var extraHeight = 1.0
    @AppStorage("outline") private var outline = false
    @AppStorage("pill") private var pill = true
    @AppStorage("screen") private var screen = "notch"
    @AppStorage("fullscreen") private var fullscreen = true
    @AppStorage("openOnHover") private var openOnHover = true
    @AppStorage("hoverDelay") private var hoverDelay = 0.18
    @AppStorage("haptics") private var haptics = true
    @AppStorage("swipeTracks") private var swipeTracks = true
    @AppStorage("swipeInvert") private var swipeInvert = true
    @AppStorage("music") private var music = true
    @AppStorage("musicHidesInFullscreen") private var musicHidesInFullscreen = true
    @AppStorage("peek") private var peek = true
    @AppStorage("extraControls") private var extraControls = true
    @AppStorage("soundShift") private var soundShift = 0.0
    @AppStorage("liveWave") private var liveWave = true
    @AppStorage("meters") private var meters = true
    @AppStorage("meterFrame") private var meterFrame = true
    @AppStorage("frameLook") private var frameLook = "all"
    @AppStorage("frameCover") private var frameCover = true
    @AppStorage("wallpaper") private var wallpaper = true
    @AppStorage("wallpaperLook") private var wallpaperLook = "wave"
    @AppStorage("scopeColor") private var scopeColor = "cover"
    @AppStorage("lyrics") private var lyrics = true
    @AppStorage("stayAwake") private var stayAwake = true
    @AppStorage("lyricsWeb") private var lyricsWeb = false
    @AppStorage("wallTurn") private var wallTurn = true
    @AppStorage("wallPluck") private var wallPluck = true
    @AppStorage("wallSketch") private var wallSketch = true
    @AppStorage("wallSketchEvery") private var wallSketchEvery = 20.0
    @AppStorage("wallSketches") private var wallSketches = ""
    @AppStorage("wallCalm") private var wallCalm = true
    @AppStorage("wallCalms") private var wallCalms = ""
    @AppStorage("wallCalmFrom") private var wallCalmFrom = 0.25
    @AppStorage("wallFormula") private var wallFormula = true
    @AppStorage("wallPlot") private var wallPlot = true
    @AppStorage("wallFormulaTo") private var wallFormulaTo = 0.7
    @AppStorage("windowWave") private var windowWave = true
    @AppStorage("drop") private var drop = true
    @AppStorage("toy") private var toy = "bolts"
    @AppStorage("toyTurns") private var toyTurns = false
    @AppStorage("acid") private var acid = true
    @AppStorage("acidForce") private var acidForce = 0.7
    @AppStorage("acidEffects") private var acidEffects = true
    @AppStorage("acidTwins") private var acidTwins = false
    @AppStorage("acidCount") private var acidCount = true
    @AppStorage("acidFrom") private var acidFrom = 0.9
    @AppStorage("acidGrid") private var acidGrid = true
    @AppStorage("acidBlow") private var acidBlow = true
    @AppStorage("acidNoise") private var acidNoise = true
    @AppStorage("acidBolts") private var acidBolts = 0.3
    @AppStorage("acidSides") private var acidSides = true
    @AppStorage("acidCursor") private var acidCursor = true
    @AppStorage("acidLure") private var acidLure = true
    @AppStorage("acidPress") private var acidPress = true
    @AppStorage("acidSeal") private var acidSeal = true
    @AppStorage("acidWarp") private var acidWarp = true
    @AppStorage("acidAway") private var acidAway = 2.0
    @AppStorage("acidNotch") private var acidNotch = "reactor"
    @AppStorage("acidLurch") private var acidLurch = true
    @AppStorage("acidBrake") private var acidBrake = true
    @AppStorage("acidMemory") private var acidMemory = true
    @AppStorage("acidWords") private var acidWords = Chant.flights.map(\.0).joined(separator: ",")
    @AppStorage("acidPhrase") private var acidPhrase = true
    @AppStorage("acidBreak") private var acidBreak = true
    @AppStorage("acidLasts") private var acidLasts = 1.5
    @AppStorage("acidPause") private var acidPause = 3.0
    @AppStorage("acidParts") private var acidParts = Breach.usual
    @AppStorage("hudVolume") private var hudVolume = true
    @AppStorage("hudBrightness") private var hudBrightness = true
    @AppStorage("hudPercent") private var hudPercent = false
    @AppStorage("alertBattery") private var alertBattery = true
    @AppStorage("alertDevice") private var alertDevice = true
    @AppStorage("alertDuration") private var alertDuration = 2.0
    @AppStorage("calendar") private var calendar = false
    @AppStorage("calendarLead") private var calendarLead = 15.0
    @AppStorage("city") private var city = ""
    @AppStorage("lockScreen") private var lockScreen = false
    @AppStorage("glow") private var glow = false
    @AppStorage("glowShape") private var glowShape = "smooth"
    @AppStorage("glowStyle") private var glowStyle = "own"
    @AppStorage("glowSpeed") private var glowSpeed = 8.0
    @AppStorage("glowWidth") private var glowWidth = 14.0
    @AppStorage("glowMusic") private var glowMusic = true
    @AppStorage("glowForce") private var glowForce = 0.5

    @State private var ownColors = Self.savedColors
    @State private var remembered = 0
    /// The effect under the pointer; nil until there was one on this page.
    @State private var seen: String?
    @State private var calendarDenied = false
    @State private var cityDraft = UserDefaults.standard.string(forKey: "city") ?? ""
    @State private var asksReset = false
    @State private var tells = false

    private static var savedColors: [OwnColor] { colorList(UserDefaults.standard.string(forKey: "glowColors") ?? "").map { OwnColor(color: Color(nsColor: $0)) } }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $place) {
                ForEach(Place.system) { Label($0.title, systemImage: $0.icon) }
                Section("Под музыку") { ForEach(Place.effects) { Label($0.title, systemImage: $0.icon) } }
            }
            .listStyle(.sidebar)
            .frame(width: 200)
            Divider()
            page
        }
        .frame(width: Self.size.width)
        .frame(minHeight: 460, idealHeight: Self.size.height, maxHeight: .infinity)
    }

    var page: some View {
        VStack(spacing: 0) {
            if let shown { Preview(name: shown, title: title(of: shown)) }
            form.id(place).scrollContentBackground(.hidden) // each page starts at its top; the preview has the same ground
        }
        .onChange(of: place) { seen = nil }
        .onChange(of: frameLook) { seen = "frame." + frameLook }
        .onChange(of: wallpaperLook) { seen = "wall." + wallpaperLook }
        .onChange(of: glowShape) { seen = "glow." + glowShape }
    }

    /// The effect to preview: the one the pointer was on last, before that what the page is about.
    private var shown: String? {
        switch place ?? .general {
        case .strip where music: seen ?? "strip"
        case .walls where music: seen ?? "wall." + wallpaperLook
        case .windows where music: seen ?? "toy." + (Toy.chosen(toy).first?.rawValue ?? "sand")
        case .hard where music: seen ?? "warp"
        case .glow: seen ?? "glow." + glowShape
        default: nil
        }
    }

    private func title(of effect: String) -> String {
        let part = effect.split(separator: ".").map(String.init), name = part.last ?? ""
        switch part.first {
        case "toy": return Toy(rawValue: name)?.title ?? ""
        case "frame": return FrameLook(rawValue: name)?.title ?? String(localized: "Все по очереди")
        case "glow": return EdgeLook(rawValue: name)?.title ?? String(localized: "Ровный свет")
        case "wall": return Breach.walls.first { $0.0 == name }?.1 ?? ""
        case "figure": return Shapes.all.first { $0.0 == name }?.1 ?? ""
        case "calm": return Shapes.calms.first { $0.0 == name }?.1 ?? ""
        case "strip": return String(localized: "Полоса приборов")
        case "edges": return String(localized: "Волна по краям окон")
        case "formulas": return String(localized: "Формулы звука")
        case "seal": return String(localized: "Пентаграмма")
        case "warp": return String(localized: "Гиперскорость")
        default: return String(localized: "Что ломается")
        }
    }

    private var form: some View {
        Form {
            switch place ?? .general {
            case .general: general
            case .music: musicPage
            case .indicators: indicators
            case .calendar: calendarPage
            case .lock: lock
            case .strip: byMusic { strip }
            case .walls: byMusic { walls }
            case .windows: byMusic { windows }
            case .hard: byMusic { hard }
            case .glow: light
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Rows

    /// A switch with what it does right under its name.
    private func row(_ title: LocalizedStringKey, _ note: LocalizedStringKey? = nil, _ on: Binding<Bool>, shows effect: String? = nil) -> some View {
        Toggle(isOn: on) {
            Text(title)
            if let note { Text(note) }
        }
        .onHover { if $0, let effect { seen = effect } }
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, note: LocalizedStringKey? = nil, _ text: (Double) -> String) -> some View {
        LabeledContent {
            // A step of the slider's own would draw a row of dots.
            Slider(value: Binding { value.wrappedValue } set: { value.wrappedValue = ($0 / step).rounded() * step }, in: range) { Text(title) }.labelsHidden().frame(width: 170)
            Text(text(value.wrappedValue)).monospacedDigit().frame(width: 52, alignment: .trailing)
        } label: {
            Text(title)
            if let note { Text(note) }
        }
    }
    private func percent(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(0))) }
    private func seconds(_ x: Double) -> String { String(localized: "\(x.formatted(.number.precision(.fractionLength(0...2)))) с") }

    /// A tick for each of `some`; `names` holds the ticked ones out of `all`; with `kind` before its name each has a preview; those of the flight share one.
    private func ticks(_ some: [(String, String)], of all: [String], _ names: Binding<String>, _ kind: String) -> some View {
        let on = Set(names.wrappedValue.split(separator: ",").map(String.init))
        return ForEach(some, id: \.0) { one in
            Toggle(one.1, isOn: Binding { on.contains(one.0) } set: { add in
                names.wrappedValue = all.filter { $0 == one.0 ? add : on.contains($0) }.joined(separator: ",")
            })
            .onHover { if $0 { seen = kind == "warp" ? kind : one.0.contains(".") ? one.0 : kind + "." + one.0 } }
        }
    }
    /// The same behind one line, for the long lists.
    private func folded(_ title: LocalizedStringKey, _ some: [(String, String)], of all: [String]? = nil, _ names: Binding<String>, _ kind: String) -> some View {
        let on = Set(names.wrappedValue.split(separator: ",").map(String.init))
        return DisclosureGroup { ticks(some, of: all ?? some.map(\.0), names, kind) } label: {
            LabeledContent(title, value: String(localized: "\(some.filter { on.contains($0.0) }.count) из \(some.count)"))
        }
    }

    /// Everything that moves with the music belongs to the music in the island.
    @ViewBuilder private func byMusic(@ViewBuilder _ content: () -> some View) -> some View {
        if music { content() } else {
            Section {
                LabeledContent("Музыка в островке выключена, поэтому эти эффекты не работают.") { Button("Включить") { music = true } }
            }
        }
    }

    // MARK: Pages

    @ViewBuilder private var general: some View {
        Section {
            LanguagePicker()
            LoginToggle()
            row("Показывать поверх полноэкранных приложений", nil, $fullscreen)
            Picker("Экран", selection: $screen) {
                Text("С вырезом").tag("notch")
                Text("Основной").tag("main")
            }
        }
        Section("Открытие островка") {
            Picker("Открывать", selection: $openOnHover) {
                Text("При наведении").tag(true)
                Text("По клику").tag(false)
            }
            if openOnHover { slider("Задержка", $hoverDelay, 0...0.8, step: 0.02, seconds) }
            row("Виброотклик трекпада", nil, $haptics)
        }
        Section("Форма островка") {
            Stepper("Запас по ширине: \(extraWidth.formatted()) pt", value: $extraWidth, in: 0...20, step: 1)
            Stepper("Запас по высоте: \(extraHeight.formatted()) pt", value: $extraHeight, in: 0...20, step: 0.5)
            row("Тонкий контур", nil, $outline)
            row("Капсула на экранах без выреза", nil, $pill)
        }
        Section {
            LabeledContent("Вводные настройки") {
                Button("Пройти снова") { tells = true }.sheet(isPresented: $tells) { Welcome { tells = false } }
            }
            LabeledContent("Стандартные настройки") {
                Button("Вернуть…") { asksReset = true }
                    .confirmationDialog("Вернуть стандартные настройки?", isPresented: $asksReset) {
                        Button("Вернуть", role: .destructive, action: reset)
                        Button("Отменить", role: .cancel) {}
                    } message: { Text("Все настройки Notchcore станут стандартными, отменить это нельзя. Память треков, язык и запуск при входе останутся.") }
            }
            LabeledContent("Закрыть Notchcore") { Button("Выйти") { NSApp.terminate(nil) } }
        }
    }

    private func reset() {
        for key in defaultSettings.keys { UserDefaults.standard.removeObject(forKey: key) }
        (ownColors, cityDraft) = (Self.savedColors, "")
    }

    @ViewBuilder private var musicPage: some View {
        Section("Островок") {
            row("Показывать музыку", "Нужно для всех эффектов под музыку.", $music)
            if music {
                row("Скрывать в полном экране", nil, $musicHidesInFullscreen)
                row("Название при смене трека", nil, $peek)
                row("Не гасить экран, пока играет музыка", "Mac не засыпает и не блокируется сам. Быстрее садится батарея.", $stayAwake)
            }
            row("Дополнительные кнопки в плеере", "«Вперемешку» и «повтор», для подкастов переход на 15 секунд. Есть не в каждом плеере.", $extraControls)
        }
        Section("Свайпы двумя пальцами") {
            row("Переключать треки влево и вправо", nil, $swipeTracks)
            if swipeTracks { row("Обратное направление", nil, $swipeInvert) }
        }
        if music {
            Section("Синхронность") {
                slider("Картинка позже звука", $soundShift, -200...300, step: 10, note: "Задержка наушников уже учтена. Спешит картинка: двигай вправо, отстаёт: влево.") { String(localized: "\(Int($0)) мс") }
            }
        }
    }

    @ViewBuilder private var strip: some View {
        Section {
            row("Полоса приборов", "Занимает свободное место в строке меню, пока играет музыка.", $meters, shows: "strip")
            if !meters { row("Живая волна в островке", "Полоски у чёлки прыгают по настоящему звуку.", $liveWave) }
        } footer: { soundNote }
        if meters {
            Section {
                row("Рамка вокруг экрана", "Лежит под строкой меню и Dock, клики проходят насквозь.", $meterFrame, shows: "frame." + frameLook)
                if meterFrame {
                    Picker("Вид", selection: $frameLook) {
                        ForEach(FrameLook.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                        Text("Все по очереди").tag("all")
                    }
                    row("Цвета из обложки трека", nil, $frameCover)
                }
            }
        }
    }
    private var soundNote: some View {
        Text("macOS попросит разрешение на запись системного звука. Notchcore только измеряет его: ничего не сохраняет и не отправляет.")
    }

    @ViewBuilder private var walls: some View {
        Section {
            row("Живые обои", "Лежат поверх обычных обоев, под значками.", $wallpaper, shows: "wall." + wallpaperLook)
            if wallpaper {
                Picker("Вид", selection: $wallpaperLook) { ForEach(Breach.walls, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Цвет", selection: $scopeColor) {
                    Text("Из обложки трека").tag("cover")
                    Text("Под музыку").tag("music")
                    Text("Зелёный").tag("green")
                    Text("Тёплый белый").tag("white")
                }
                row("Новый трек: экран гаснет в точку", nil, $wallTurn)
            }
        }
        if wallpaper {
            Section {
                row("Показывать слова", "Название и исполнитель уходят в открытую базу lrclib.net. Если слов там нет, внизу стоит название трека.", $lyrics)
                if lyrics { row("Слова и для музыки из браузера", "Тогда в базу слов уходят и названия видео, которые ты смотришь.", $lyricsWeb) }
            } header: { Text("Слова песни") }
        }
        if wallpaper, wallpaperLook == "wave" {
            Section("Линия") {
                row("Цепляется за курсор", "Тянется за ним, как струна, и звенит, когда сорвётся.", $wallPluck)
                row("Росчерки", "На дропе и на сильных ударах линия рисует фигуру.", $wallSketch)
                if wallSketch {
                    slider("Между дропами раз в", $wallSketchEvery, 10...90, step: 5, seconds)
                    folded("Фигуры росчерков", Shapes.all, $wallSketches, "figure")
                }
                row("Фигура на спокойном треке", "Складывается через 6 секунд тихой музыки.", $wallCalm)
                if wallCalm {
                    slider("Спокойный: жёсткость ниже", $wallCalmFrom, 0.05...0.6, step: 0.05, percent)
                    folded("Спокойные фигуры", Shapes.calms, $wallCalms, "calm")
                }
            }
            Section("Формулы") {
                row("Формулы звука", "Слева сверху бас, справа снизу голоса и мелодия.", $wallFormula, shows: "formulas")
                if wallFormula {
                    row("Графики к ним", nil, $wallPlot)
                    slider("Видны: жёсткость ниже", $wallFormulaTo, 0.1...1, step: 0.05, percent)
                }
            }
        }
    }

    @ViewBuilder private var windows: some View {
        Section {
            row("Волна по краям окон", "Обтекает три передних окна, цвета из обложки трека.", $windowWave, shows: "edges")
        }
        Section {
            row("Игрушки на окнах", "Держатся за края окон. Клики проходят насквозь, хватать мышкой можно только капли.", $drop)
            if drop {
                ticks(Toy.allCases.map { ($0.rawValue, $0.title) }, of: Toy.allCases.map(\.rawValue), $toy, "toy")
                if Toy.chosen(toy).count > 1 { row("По одной, новая с каждым треком", nil, $toyTurns) }
            }
        } footer: {
            if drop { Text("Чем больше игрушек сразу, тем больше работы компьютеру. Если окна заняли весь экран, игрушки прячутся.") }
        }
    }

    @ViewBuilder private var hard: some View {
        let line = wallpaper && wallpaperLook != "figure"
        Section {
            row("Эффекты жёстких треков", "Чем плотнее и грязнее звук, тем ядовитее цвета и сильнее всё ломается.", $acid)
            if acid {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    LabeledContent("Жёсткость сейчас", value: percent(Double(island.meters.lock.withLock { island.meters.hardness })))
                }
                slider("Сила цвета", $acidForce, 0...1, step: 0.1, percent)
                slider("Полная сила при жёсткости", $acidFrom, 0.5...1, step: 0.05, percent)
                if wallpaper { row("Счётчик на обоях", nil, $acidCount) }
            }
        } footer: {
            Text("Осторожно: молнии, помехи и гиперскорость мерцают.")
        }
        if acid {
            Section("Что ломается") {
                if acidForce > 0 {
                    row("Срывы на ударах", "Сбивается развёртка у полосы, рамки и обоев.", $acidEffects, shows: "break")
                    if acidEffects, wallpaper { row("Помехи на весь экран", nil, $acidNoise, shows: "break") }
                    row("Цветные двойники линии", nil, $acidTwins, shows: "break")
                }
                if line {
                    row("Сетка гнётся", nil, $acidGrid, shows: "break")
                    row("Осциллограф разносит", nil, $acidBlow, shows: "break")
                }
            }
            Section("Молнии") {
                if !(drop && Toy.chosen(toy).contains(.bolts)) {
                    LabeledContent("Сами по себе бьют, только когда включена игрушка «Разряды».") {
                        Button("Включить") { toy = Toy.allCases.filter { $0 == .bolts || drop && Toy.chosen(toy).contains($0) }.map(\.rawValue).joined(separator: ","); drop = true }
                    }
                }
                slider("Бьют от жёсткости", $acidBolts, 0...0.95, step: 0.05, percent)
                row("Бьют и с боков экрана", nil, $acidSides, shows: "toy.bolts")
                row("Изредка заряжают курсор", "Заряд держится 10 секунд.", $acidCursor, shows: "toy.bolts")
                if acidCursor {
                    row("Бьют в заряженный курсор", nil, $acidLure)
                    row("Нажатие притягивает молнии", nil, $acidPress)
                }
            }
            Section("Пентаграмма и гиперскорость") {
                if wallpaper {
                    row("Пентаграмма при 100 %", nil, $acidSeal, shows: "seal")
                    if acidSeal { flight }
                } else {
                    LabeledContent("Нужны живые обои.") { Button("Включить") { wallpaper = true } }
                }
            }
            Section("Прорыв других эффектов") {
                row("Прорываются выключенные эффекты", "На пределе жёсткости ненадолго появляется то, что отмечено ниже.", $acidBreak)
                if acidBreak {
                    slider("Держатся", $acidLasts, 0.5...5, step: 0.5, seconds)
                    Picker("Как часто", selection: $acidPause) {
                        Text("Редко").tag(10.0)
                        Text("Средне").tag(3.0)
                        Text("Часто").tag(1.0)
                    }
                    ForEach(Breach.parts, id: \.title) { part in
                        folded(LocalizedStringKey(part.title), part.names.map { ($0.name, $0.title) }, of: Breach.parts.flatMap(\.names).map(\.name), $acidParts, "toy")
                    }
                }
            }
        }
    }

    @ViewBuilder private var flight: some View {
        row("Уносит в гиперскорость", nil, $acidWarp, shows: "warp")
        if acidWarp {
            slider("Гиперскорость через", $acidAway, 1...6, step: 0.5, seconds)
            if meters {
                Picker("Полоса у чёлки в полёте", selection: $acidNotch) {
                    Text("Реактор").tag("reactor")
                    Text("Пульт").tag("panel")
                    Text("По очереди").tag("turns")
                    Text("Обычные измерители").tag("off")
                }
            }
            row("Ускорение на басах", nil, $acidLurch)
            row("Ждёт дропа", "Слышит разгон и затишье и срывается вместе с ударом.", $acidBrake)
            if acidBrake {
                row("Запоминать треки", "Хранит только уровни звука, чтобы знать дропы заранее.", $acidMemory)
                LabeledContent("Запомнено треков: \(remembered)") {
                    Button("Забыть все") { Recall.forget(); remembered = Recall.count }.disabled(remembered == 0)
                }.onAppear { remembered = Recall.count }
            }
            if lyrics {
                folded("Слова песни в полёте", Chant.flights, $acidWords, "warp") // each line in the next way
                if acidBrake { row("Дроп разбивает строку", "В затишье она собирается вокруг пентаграммы.", $acidPhrase) }
            } else {
                Text("Здесь могут лететь слова песни: включи «Показывать слова» в разделе «Обои».").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var light: some View {
        Section {
            row("Бегущая подсветка", "Свет по краям экрана огибает островок. В полном экране не видна.", $glow, shows: "glow." + glowShape)
            if glow {
                Picker("Вид", selection: $glowShape) {
                    Text("Ровный свет").tag("smooth")
                    ForEach(EdgeLook.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Цвета", selection: $glowStyle) {
                    Text("RGB").tag("rainbow")
                    Text("Градиент").tag("gradient")
                    Text("Огненные").tag("fire")
                    Text("Свои").tag("own")
                }
                if glowStyle == "own" { ownColorsRow }
                slider("Круг за", $glowSpeed, 2...20, step: 1, seconds)
                slider("Ширина", $glowWidth, 4...40, step: 2) { "\(Int($0)) pt" }
            }
        }
        if glow {
            Section {
                row("Прыгать под музыку", nil, $glowMusic)
                if glowMusic { slider("Сила прыжка", $glowForce, 0.1...1, step: 0.1, percent) }
            } footer: { if glowMusic { soundNote } }
        }
    }

    private var ownColorsRow: some View {
        LabeledContent("Свои цвета") {
            HStack(spacing: 6) {
                ForEach($ownColors) { $item in
                    ColorPicker("Цвет", selection: $item.color, supportsOpacity: false).labelsHidden()
                }
                Button { ownColors.removeLast() } label: { Label("Убрать последний цвет", systemImage: "minus").frame(width: 12, height: 14) }.disabled(ownColors.count < 2)
                Button { ownColors.append(OwnColor(color: .white)) } label: { Label("Добавить цвет", systemImage: "plus").frame(width: 12, height: 14) }.disabled(ownColors.count > 5)
            }
            .labelStyle(.iconOnly)
        }
        .onChange(of: ownColors) { _, colors in
            UserDefaults.standard.set(colorText(colors.map { NSColor($0.color) }), forKey: "glowColors")
        }
    }

    @ViewBuilder private var indicators: some View {
        Section("Вместо системных") {
            if !AXIsProcessTrusted() {
                LabeledContent("Системные ползунки скроются, когда ты дашь Notchcore «Универсальный доступ».") {
                    Button("Открыть") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
                }
            }
            row("Громкость", nil, $hudVolume)
            row("Яркость", nil, $hudBrightness)
            row("Показывать проценты", nil, $hudPercent)
        }
        Section("Уведомления") {
            row("Зарядка и низкий заряд", nil, $alertBattery)
            row("Смена устройства вывода звука", nil, $alertDevice)
            slider("Длительность", $alertDuration, 1...5, step: 0.5, seconds)
        }
    }

    @ViewBuilder private var calendarPage: some View {
        Section("Календарь") {
            Toggle("Показывать события", isOn: $calendar)
                .onChange(of: calendar) { _, on in
                    guard on else { return }
                    requestCalendar { granted in
                        calendarDenied = !granted
                        if !granted { calendar = false }
                    }
                }
            if calendarDenied {
                Text("Нет доступа. Разреши его в разделе «Конфиденциальность и безопасность» → «Календари».").font(.caption).foregroundStyle(.red)
            }
            if calendar {
                Picker("Напоминать в островке за", selection: $calendarLead) {
                    ForEach([5.0, 10, 15, 30, 60], id: \.self) { Text("\(Int($0)) мин").tag($0) }
                }
            }
        }
        Section {
            TextField("Город", text: $cityDraft, prompt: Text("Выключено"))
                .onSubmit { city = cityDraft.trimmingCharacters(in: .whitespaces) }
            if !city.isEmpty {
                LabeledContent("Сейчас", value: island.weather.map { "\($0.place): \($0.temperature)°" } ?? String(localized: "Не удалось загрузить"))
            }
        } header: { Text("Погода") } footer: {
            Text("Введи город и нажми Return. Его название отправится сервису Open-Meteo. Пустое поле выключает погоду, геолокация не используется.")
        }
    }

    private var lock: some View {
        Section {
            row("Показывать виджеты", "Трек, заряд, погода и время ближайшего события, без его названия.", $lockScreen)
        } footer: {
            Text("Экспериментально. Виджеты увидит любой, кто смотрит на экран.")
        }
    }
}
