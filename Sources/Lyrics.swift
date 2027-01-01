import AppKit

struct LyricLine: Equatable {
    struct Word: Equatable { var time: Double, text: String }
    /// `words`: when each of them is sung, if the database knows.
    var time: Double, text: String, words: [Word] = []

    /// Lines like "[01:02.50] words"; one line may be sung at several times.
    static func parse(_ text: String) -> [LyricLine] {
        text.split(whereSeparator: \.isNewline).flatMap { row -> [LyricLine] in
            var rest = Substring(row), times: [Double] = []
            while rest.hasPrefix("["), let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return [] } // [ar: ...] and the like
                times.append(minutes * 60 + seconds)
                rest = rest[rest.index(after: end)...]
            }
            return times.map { LyricLine(time: $0, text: rest.trimmingCharacters(in: .whitespaces)) }
        }.sorted { $0.time < $1.time }
    }

    /// The database's own file, YAML that always looks the same: lines with their times, and in them the words with theirs.
    /// shortcut: reads only this one layout; anything else gives nothing, and the plain lines are taken. Use a real parser if the file changes.
    static func parse(file: String) -> [LyricLine] {
        func plain(_ text: Substring) -> String {
            let text = text.drop { $0 == " " }
            if text.hasPrefix("\"") { return (try? JSONDecoder().decode(String.self, from: Data(text.utf8))) ?? "" }
            return text.hasPrefix("'") && text.hasSuffix("'") && text.count > 1 ? String(text.dropFirst().dropLast()).replacing("''", with: "'") : String(text)
        }
        var out: [LyricLine] = [], end = 0.0, inside = false, deep = false, open = false, fresh = false
        for row in file.split(whereSeparator: \.isNewline) {
            guard row.hasPrefix(" ") || row.hasPrefix("-") else { inside = row.hasPrefix("lines:"); continue }
            guard inside else { continue }
            let field = row.drop { $0 == " " }
            if field.hasPrefix("- text:") {
                deep = row.hasPrefix(" ")
                let text = plain(field.dropFirst(7))
                if !deep { out.append(LyricLine(time: -1, text: text.trimmingCharacters(in: .whitespaces))); open = false; continue }
                guard let last = out.indices.last else { return [] }
                // A word in syllables stays one; Chinese and Japanese have no spaces.
                fresh = !open || out[last].words.isEmpty
                if fresh { out[last].words.append(Word(time: -1, text: text.trimmingCharacters(in: .whitespaces))) } else { out[last].words[out[last].words.count - 1].text += text.trimmingCharacters(in: .whitespaces) }
                open = !text.hasSuffix(" ") && !text.unicodeScalars.contains { $0.value > 0x2E80 }
            } else if field.hasPrefix("start_ms:"), let ms = Double(field.dropFirst(9).trimmingCharacters(in: .whitespaces)), let last = out.indices.last {
                if deep { if fresh { out[last].words[out[last].words.count - 1].time = ms / 1000 } } else {
                    out[last].time = ms / 1000
                    if end > 0, ms / 1000 - end > 4 { out.insert(LyricLine(time: end, text: ""), at: last) } // a pause
                }
            } else if !deep, field.hasPrefix("end_ms:"), let ms = Double(field.dropFirst(7).trimmingCharacters(in: .whitespaces)) { end = ms / 1000 }
        }
        for i in out.indices { out[i].words.removeAll { $0.time < 0 || $0.text.isEmpty } }
        return out.filter { $0.time >= 0 }.sorted { $0.time < $1.time }
    }

    private struct Song: Decodable {
        var duration: Double?, syncedLyrics: String?, lyricsfile: String?
        /// With the time of each word if most of them are there: the file may part the lines in another way.
        func lines(_ lines: [LyricLine]) -> [LyricLine] {
            let file = parse(file: lyricsfile ?? "")
            func letters(_ texts: [String]) -> Int { texts.reduce(0) { $0 + $1.count(where: \.isLetter) } }
            let timed = letters(file.flatMap(\.words).map(\.text))
            return timed > 0 && timed * 10 >= max(letters(lines.map(\.text)), letters(file.map(\.text))) * 8 ? file : lines
        }
    }

    /// The versions of the same length: the words of another recording would come at the wrong time. If there are none, the length that most have:
    /// silence at the end may differ, and a player that blends its tracks reports them some seconds shorter.
    static func pick(_ data: Data, duration: Double) throws -> [LyricLine] {
        let all = try JSONDecoder().decode([Song].self, from: data).map { one in let hand = parse(one.syncedLyrics ?? ""); return (length: one.duration ?? 0, hand: hand, lines: one.lines(hand)) }.filter { abs($0.length - duration) <= 8 && !$0.lines.isEmpty }
        // The times of the words come from the sound itself, those of the lines from somebody's hand: up to a second away.
        let timed = all.filter { $0.lines.contains { !$0.words.isEmpty } }
        for some in [timed, all] {
            let same = some.filter { abs($0.length - duration) <= 1.5 }
            if !same.isEmpty { return mended(agreed(same.map(\.lines)), by: all.filter { abs($0.length - duration) <= 1.5 }.map(\.hand)) }
        }
        let some = timed.isEmpty ? all : timed
        let most = some.map { one in some.filter { abs($0.length - one.length) <= 1 } }.max { $0.count < $1.count } ?? []
        return mended(agreed(most.map(\.lines)), by: most.map(\.hand))
    }

    private static func key(_ line: LyricLine) -> String { line.text.lowercased().filter(\.isLetter) }

    /// The machine that timed the words sometimes spreads a line over a long pause, so it comes many seconds early: such a line has a hole inside.
    /// Then it starts where somebody else heard it, if that is before the next one, and its words are guessed.
    static func mended(_ lines: [LyricLine], by hands: [[LyricLine]]) -> [LyricLine] {
        var out = lines
        for (i, line) in lines.enumerated() where zip(line.words, line.words.dropFirst()).contains(where: { $1.time - $0.time > 5 }) {
            let end = lines[(i + 1)...].first { !$0.text.isEmpty }?.time ?? .infinity
            let heard = hands.compactMap { $0.filter { key($0) == key(line) && $0.time > line.time + 1.5 && $0.time < end }.map(\.time).min() }.sorted()
            if !heard.isEmpty { out[i] = LyricLine(time: heard[heard.count / 2], text: line.text) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// People timed the same song up to a second apart: the version in the middle of all of them is the likeliest to be right.
    static func agreed(_ versions: [[LyricLine]]) -> [LyricLine] {
        guard let first = versions.first else { return [] }
        let times = Dictionary(grouping: first.filter { !key($0).isEmpty }, by: key).mapValues { $0.map(\.time) }
        let shifts = versions.compactMap { lines -> (off: Double, lines: [LyricLine])? in
            let offs = lines.compactMap { line in times[key(line)]?.map { line.time - $0 }.min { abs($0) < abs($1) } }.sorted()
            return offs.count * 2 < first.count ? nil : (offs[offs.count / 2], lines)
        }.sorted { $0.off < $1.off }
        return shifts.isEmpty ? first : shifts[(shifts.count - 1) / 2].lines
    }

    /// "Song - Remastered 2011" and "Song (feat. Someone)" are just "Song" elsewhere.
    static func plain(_ title: String) -> String {
        let end = [" - ", " (", " ["].compactMap { title.range(of: $0)?.lowerBound }.min() ?? title.endIndex
        return end == title.startIndex ? title : String(title[..<end])
    }

    /// What to look for, one after the other: some players name every guest among the artists, and the database only the first.
    /// A page on the web often says "Artist - Song (Official Video)" by the channel "Artist - Topic".
    static func names(_ title: String, _ artist: String, web: Bool = false) -> [[String]] {
        if web {
            let channel = artist.replacing(" - Topic", with: "")
            guard let dash = title.range(of: " - ") else { return names(title, channel) }
            return names(String(title[dash.upperBound...]), String(title[..<dash.lowerBound])) + [[title, channel]]
        }
        let first = artist.components(separatedBy: ", ")[0]
        return [[title, artist], [plain(title), artist], [plain(title), first]].reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func load(_ track: Track, web: Bool) async throws -> [LyricLine] {
        for name in names(track.title, track.artist, web: web) {
            var url = URLComponents(string: "https://lrclib.net/api/search")!
            url.queryItems = [URLQueryItem(name: "track_name", value: name[0]), URLQueryItem(name: "artist_name", value: name[1])]
            var request = URLRequest(url: url.url!)
            request.setValue("music player", forHTTPHeaderField: "User-Agent") // nothing about this Mac
            let lines = try pick(await URLSession.shared.data(for: request).0, duration: track.duration)
            if !lines.isEmpty { return lines }
        }
        return []
    }
}

/// Finds the words for each new track while the wallpaper is on; sends nothing otherwise.
/// Players give no words to other apps, Spotify included, so they come from the open database lrclib.net.
final class LyricsFeed {
    /// Whatever opens web pages. Its web apps and helpers have longer identifiers that begin the same.
    static func isBrowser(_ app: String, among browsers: [String]) -> Bool { (browsers + ["com.apple.WebKit"]).contains { app == $0 || app.hasPrefix($0 + ".") } }
    private static func isBrowser(_ app: String) -> Bool { isBrowser(app, among: NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier }) }
    private let island: Island
    private var asked = ""

    init(island: Island) { self.island = island }

    func follow() {
        guard setting("lyrics") else {
            if !island.lyrics.isEmpty { island.lyrics = [] }
            return asked = ""
        }
        guard setting("wallpaper"), let track = island.track, track.isPlaying else { return }
        let song = track.title + "\n" + track.artist
        guard song != asked else { return }
        (asked, island.lyrics) = ("", [])
        // The first report about a song may lack its length or player: then the next one asks.
        guard let app = track.app, !app.isEmpty, app != "com.apple.TV", track.podcast != true, !track.artist.isEmpty, track.duration > 0 else { return }
        let web = Self.isBrowser(app)
        guard !web || setting("lyricsWeb") else { return } // the names of videos are nobody's business unless the user says so
        asked = song
        Task { @MainActor in
            do {
                let lines = try await LyricLine.load(track, web: web)
                if song == asked { island.lyrics = lines }
            } catch {
                if song == asked { asked = "" } // no connection: the player's next report tries again
            }
        }
    }
}
