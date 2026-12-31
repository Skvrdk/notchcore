import AppKit

struct LyricLine: Equatable {
    var time: Double, text: String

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

    private struct Song: Decodable { var duration: Double?, syncedLyrics: String? }

    /// The version of the song closest in length: the words of another one would come at the wrong time. A few seconds are mostly silence at the end.
    static func pick(_ data: Data, duration: Double) throws -> [LyricLine] {
        let songs = try JSONDecoder().decode([Song].self, from: data).map { (off: abs(($0.duration ?? 0) - duration), lines: parse($0.syncedLyrics ?? "")) }
        return songs.filter { $0.off <= 8 && !$0.lines.isEmpty }.min { $0.off < $1.off }?.lines ?? []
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
