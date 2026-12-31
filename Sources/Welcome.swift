import SwiftUI

/// The first choices, in three steps. At the first launch they come before macOS asks for anything and before the first request to the network.
struct Welcome: View {
    /// Without `quit` they are only gone through once more, from the settings.
    var quit: (() -> Void)?
    @State var step = 0
    let done: () -> Void

    @AppStorage("meters") private var meters = true
    @AppStorage("meterFrame") private var meterFrame = true
    @AppStorage("wallpaper") private var wallpaper = true
    @AppStorage("windowWave") private var windowWave = true
    @AppStorage("drop") private var drop = true
    @AppStorage("openOnHover") private var openOnHover = true
    @AppStorage("hudVolume") private var hudVolume = true
    @AppStorage("hudBrightness") private var hudBrightness = true
    @AppStorage("acid") private var acid = true
    @AppStorage("lyrics") private var lyrics = true

    static let size = CGSize(width: 480, height: 570)
    private static let titles = [(String(localized: "Что оживает под музыку"), String(localized: "Всё это можно поменять потом в настройках.")),
                                 (String(localized: "Как ведёт себя чёлка"), String(localized: "Наведи на неё, и откроется плеер.")),
                                 (String(localized: "Что стоит знать"), String(localized: "Последний шаг перед началом."))]

    /// Nobody has chosen anything yet: no setting of the app is stored. A first launch that was broken off starts over.
    static func isDue(_ stored: [String: Any]?) -> Bool {
        if let welcomed = stored?["welcomed"] as? Bool { return !welcomed }
        return !(stored ?? [:]).keys.contains { defaultSettings[$0] != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                Text(Self.titles[step].0).font(.title2.bold())
                Text(step == 1 && !openOnHover ? String(localized: "Нажми на неё, и откроется плеер.") : Self.titles[step].1).foregroundStyle(.secondary)
            }
            .padding(.top, 20)
            Form {
                switch step {
                case 0: effects
                case 1: notch
                default: facts
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack {
                if step > 0 { Button("Назад") { step -= 1 } } else if let quit { Button("Выйти", action: quit) }
                Spacer()
                if step < 2 { Button("Дальше") { step += 1 }.keyboardShortcut(.defaultAction) } else {
                    Button(quit == nil ? "Готово" : "Начать", action: done).keyboardShortcut(.defaultAction)
                }
            }
            .overlay { Text("\(step + 1) из 3").foregroundStyle(.secondary) }
            .padding(20)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func row(_ title: LocalizedStringKey, _ note: LocalizedStringKey, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            Text(title)
            Text(note)
        }
    }

    @ViewBuilder private var effects: some View {
        Section {
            row("Полоса приборов", "Спектр, волна и уровни в свободном месте строки меню.", $meters)
            if meters { row("Рамка вокруг экрана", "В том же стиле, цвета из обложки трека.", $meterFrame) }
            row("Живые обои", "Осциллограф на столе, фигуры и формулы.", $wallpaper)
            row("Волна по краям окон", "Обтекает три передних окна.", $windowWave)
            row("Игрушки на окнах", "Сначала это разряды, в настройках есть ещё девять.", $drop)
        }
    }

    @ViewBuilder private var notch: some View {
        Section {
            Picker("Открывать плеер", selection: $openOnHover) {
                Text("При наведении").tag(true)
                Text("По клику").tag(false)
            }
            row("Громкость в чёлке", "Вместо системного ползунка.", $hudVolume)
            row("Яркость в чёлке", "Вместо системного ползунка.", $hudBrightness)
            LoginToggle()
        } footer: {
            Text("Значка в строке меню нет. Настройки открывает шестерёнка в плеере или повторный запуск программы.")
        }
    }

    @ViewBuilder private var facts: some View {
        Section {
            row("Эффекты жёстких треков", "Молнии, помехи и гиперскорость мерцают. Выключи, если ты или кто-то рядом чувствителен к вспышкам.", $acid)
            if wallpaper { row("Слова песен на обоях", "Название и исполнитель каждого трека уходят в открытую базу lrclib.net.", $lyrics) }
        }
        Section("О чём спросит macOS") {
            LabeledContent {} label: {
                Text("Запись системного звука")
                Text("Нужна эффектам под музыку. Звук только измеряется, он не сохраняется и никуда не уходит.")
            }
            LabeledContent {} label: {
                Text("Универсальный доступ")
                Text("Нужен, чтобы громкость и яркость были в чёлке, а системные ползунки не появлялись.")
            }
        }
    }
}
