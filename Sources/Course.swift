import Foundation

/// Counts the beats, also through a rest without any: dance music changes every four beats, and most of all every sixteen.
struct Count {
    /// Beats so far, seconds of one, and how well the bass falls on them, from 0 to 1.
    private(set) var beats: Float = 0, period: Float = 0, sure: Float = 0
    /// The beat at which the last part of the track began.
    private(set) var from: Float = 0
    /// Each push of the bass as an arrow on a dial that turns once a beat: pushes on the beat add up, all others cancel out.
    private var sum = SIMD2<Float>.zero, mass: Float = 0, last: Float = 0
    /// Seconds since the first bass or since this part began: the tempo is known only later, and may change.
    private var gone: Float = 0

    mutating func step(_ bass: Float, tempo: Float, pass: Float) {
        if gone > 0 || bass > 0.05 { gone += pass }
        if tempo > 0, abs(60 / tempo - period) > 0.04 * period { (period, sum, mass, sure) = (60 / tempo, .zero, 0, 0); (beats, from) = (gone / period, 0) }
        guard period > 0 else { return }
        beats += pass / period
        let level = log(bass + 0.03), push = max(level - last - 0.05, 0) * bass * bass, turn = 2 * Float.pi * beats
        last = level
        guard tempo > 0 else { return } // in a rest it only goes on
        let fade = exp(-pass / 4)
        sum = sum * fade + push * SIMD2(cos(turn), sin(turn))
        mass = mass * fade + push
        sure = mass > 0.5 ? (sum.x * sum.x + sum.y * sum.y).squareRoot() / mass : 0
        guard sure > 0.3 else { return }
        let off = atan2(sum.y, sum.x) / (2 * .pi), back = off * pass * 1.5
        beats -= back
        period *= 1 + back * 0.006
        let (c, s) = (cos(2 * .pi * back), sin(2 * .pi * back))
        sum = SIMD2(sum.x * c + sum.y * s, sum.y * c - sum.x * s)
    }
    /// A new part begins at the nearest beat: a drop, or the first bass.
    mutating func part() { (from, gone) = (beats.rounded(), 0) }
    /// The bass went away `ago` seconds back. Its last bar often lacks some kicks, so the rest begins where the next whole bar would.
    mutating func rest(_ ago: Float) {
        guard period > 0 else { return }
        from += (((beats - ago / period - 0.2 - from) / 4).rounded(.up)) * 4
        gone = (beats - from) * period
    }
    /// Seconds until sixteen beats of this part, or a multiple of them, are over.
    var due: Float? {
        guard sure > 0.5 else { return nil }
        let left = (from - beats).truncatingRemainder(dividingBy: 16)
        return (left < 0 ? left + 16 : left) * period
    }
    /// How well a moment `ago` seconds back fits the count: 0 beside it, 1 at the start of a bar or while nothing is known, 2 after sixteen beats or a multiple.
    func fits(_ ago: Float) -> Int {
        guard sure > 0.5 else { return 1 }
        let place = beats - ago / period - from
        func on(_ beats: Float) -> Bool { abs(place - (place / beats).rounded() * beats) < 0.35 }
        return place > 12 && on(16) ? 2 : on(4) ? 1 : 0
    }
}

/// Where a track is: it plays, it rests without its bass, it runs up to a drop, it holds its breath, it drops. Stepped sixty times a second of sound.
struct Course {
    /// How long the rest lasts and how sure the run-up is, both from 0 to 1.
    private(set) var rest: Float = 0
    /// What is heard of a run-up, and what an earlier listening knows: then nothing leads anywhere but to the drops of that time, and their last seconds always count as one.
    private var rising: Float = 0
    private(set) var ahead: Float?
    /// Without that a run-up is taken to end where the count says so.
    var runup: Float {
        if let ahead { return ahead > 20 ? 0 : max(rising, min(max(1 - ahead / 7, 0), 1)) }
        guard rising > 0.35, let due = count.due else { return rising }
        return max(rising, 1 - due / 3.5)
    }
    private(set) var count = Count()
    /// Only the last three seconds before a drop are worth holding back for: a run-up is heard much sooner. If none comes by the end of the count, it goes on without.
    private(set) var expects = false
    /// For how long a run-up has been heard.
    private var climbing: Float = 0, patience: Float = 0
    /// How much is held back for the drop right now.
    var closing: Float { expects ? max(ahead.map { 1 - $0 / 6 } ?? rising, 0.6) : 0 }
    /// The moment of silence between the run-up and the drop.
    private(set) var breath = false
    /// Counts the drops, and how much was waiting for the last one.
    private(set) var drops = 0, force: Float = 0
    /// Many tracks begin with a run-up that leads nowhere: nothing is expected of one before it has played for a while, and longer without any bass.
    var settled: Bool { ahead != nil || played > 20 && known > 2 || played > 40 }
    private var played: Float = 0
    /// The bass has been playing for two seconds, and nothing runs up: only then is a loud passage more than the noise before a drop. After forty seconds without any bass a track is taken for one that has none.
    var full: Bool { (carried > 2 || known < 2 && played > 40) && (ahead ?? 99) > 8 }
    private var carried: Float = 0
    /// A rest in which the music is quiet too; a loud one only has no bass.
    var lull: Float { rest * quiet }
    private(set) var quiet: Float = 0
    /// The track's own bass was here in the last second; other hits don't count.
    var bassy: Bool { since < 1 }
    /// What a drop will let go of.
    var tension: Float { max(rest, runup) }
    /// Breaks last up to a minute, also those that only sound muffled while the bass goes on; the drop comes after that.
    /// A quiet one is given up after 17 seconds, which ends the flight at about the twentieth, unless a run-up is heard or the drop is known to be near.
    var waits: Bool { (ahead ?? 0) < 75 && (tension > 0.05 && since < 75 || dull > 0.5) && (dull < 17 || runup > 0.3 || (ahead ?? 99) < 20) || dropped < 3.5 }
    /// For how long there has been nothing as bright as the track can be, and how bright that is.
    private var dull: Float = 0, bright: Float = 0

    /// The loudest bass of the last time and the loudest of all the rest.
    private var usual: Float = 0, crown: Float = 0
    /// Seconds since the bass was last here, since the last drop, of the bass that is back, and of the silence.
    private var since: Float = 0, dropped: Float = 9, back: Float = 0, hush: Float = 0, mute: Float = 0
    private var beat: Float = 0.5
    /// The level above the bass, that of the treble, and how much brighter it is than the middle, short and long; what a new hit has to rise above; hits a second, short and long.
    private var near = SIMD3<Float>(repeating: -7), wide = SIMD3<Float>(repeating: -7), floor: Float = -7, quick: Float = 0, slow: Float = 0, last = 9
    private static let pass: Float = 1 / 60

    /// The peaks of bass, middle and treble in this sixtieth of a second.
    /// `ahead`: the seconds to the next drop, if they are known.
    mutating func step(_ bass: Float, _ middle: Float, _ treble: Float, tempo: Float, ahead: Float? = nil) {
        self.ahead = ahead
        let pass = Self.pass, upper = max(middle, treble), all = max(bass, upper), level = log(upper + 1e-3), high = log(treble + 1e-3), now = SIMD3(level, high, high - log(middle + 1e-3))
        func ease(_ x: inout Float, _ to: Float, _ time: Float) { x += (to - x) * (1 - exp(-pass / time)) }
        dropped += pass
        crown = max(upper, crown * exp(-pass / 20))
        bright = max(upper, bright * exp(-pass / 90))
        dull = upper > bright * 0.35 || mute > 3 ? 0 : dull + pass
        // The bass that belongs here is remembered through a long rest. Before the first one, a track without any bass is taken for one that rests.
        let here = bass > usual * 0.5 && bass > 0.02
        usual = max(bass, usual * exp(-pass / (since < 1 ? 20 : 90)), known < 2 ? crown * 0.6 : 0)
        if here { known += pass }
        if here, tempo > 0 { beat = 60 / min(max(tempo, 80), 190) }

        // A run-up: hits that come faster and faster, and a noise that rises.
        last += 1
        let hit = level > floor + 0.3 && last > 2 && upper > crown * 0.12
        if hit { last = 0 }
        floor = hit ? level : max(floor - 0.12, min(level, floor + 0.3) - 0.05)
        ease(&quick, hit ? 60 : 0, 0.7)
        ease(&slow, hit ? 60 : 0, min(max(heard, 0.7), 4)) // at a track's start there is nothing to compare with yet
        let silent = all < max(crown, usual) * 0.16
        if !silent, heard == 0 { (near, wide) = (now, now) }
        if !silent { heard += pass; for i in 0..<3 { ease(&near[i], now[i], 0.6); ease(&wide[i], now[i], min(max(heard, 0.6), 4)) } }
        let faster = min(max((quick / max(slow, 1.5) - 1.25) / 0.6, 0), 1) * min(quick / 5, 1), rises = min(max(((near - wide).max() - 0.12) / 0.4, 0), 1)
        hush = silent ? hush + pass : 0
        mute = all < 0.01 ? mute + pass : 0
        if mute == 0 { played += pass }

        // Between two kicks the bass is away too: only more than a beat of it is a rest.
        let away = since > max(0.5, 1.3 * beat)
        if mute > 3 { // the track is over
            ease(&rising, 0, 0.5); ease(&rest, 0, 0.5)
        } else if !silent {
            let sure = dropped < 4 ? 0 : away ? min(faster + rises, 1) : min(max(faster + rises - 0.15, 0), 1)
            ease(&rising, sure, sure > rising ? 0.7 : away ? 8 : 4)
        }
        breath = hush > 0.12 && hush < 3 && runup > 0.35
        if away, mute < 3 { ease(&rest, 1, 1) }
        ease(&quiet, silent ? 1 : 1 - min(max(exp(near[0]) / max(crown, 1e-3) / 0.25 - 0.4, 0), 1), 0.4)

        carried = away || rising > 0.35 || known < 2 ? 0 : carried + pass

        // The drop: a kick alone may be a fill, before a drop there are many. The bass has to stay, or the rest of the music has to come back with it, or five kicks in a row.
        sharp = high > near[1] + 1.1 && treble > crown * 0.2 ? sharp + 1 : 0
        let strong = bass > usual * 0.6
        // The tempo of a rest is that of its melody, so there the old one goes on.
        count.step(bass / max(usual, 0.02), tempo: away || rising > 0.35 ? 0 : tempo, pass: pass)
        if away, !rested { count.rest(since) }
        rested = away
        if strong { (kicks, gone) = (gone > 0.12 ? kicks + 1 : max(kicks, 1), 0) } else { gone += pass }
        if away { kicks = strong ? 1 : 0 }
        back = here ? min(back + pass, 0.3) : max(back - pass / 2, 0)
        let ready = away || since > 0.4 * beat && rising > 0.35 && breathed
        breathed = hush > 0.12 || breathed && since > 0.05
        // A bass that fades in slowly is no drop.
        let sudden = bass > under * 2
        under += (bass - under) * (bass > under ? 0.15 : 1 - exp(-pass / 0.3))
        armed = ready ? 4 : max(armed - 1, 0) // a kick needs some steps to get to its top
        if here, armed > 0, sudden, known > 2 || bass > upper * 0.6 { if waiting == 0 { came = 0 }; waiting = 1.4 * beat }
        came += pass
        if strong, waiting > 0 { waiting = 1.4 * beat }
        let body = log(middle + 1e-3)
        if waiting > 0 { rich = body > before + 1.1 ? rich + 1 : 0 } else { rich = 0; ease(&before, body, 0.25) }
        // Sixteen beats after the rest began little is needed to believe it, beside a bar more.
        let fits = count.fits(came), signs = back > (fits == 0 ? 0.28 : fits == 2 ? 0.1 : 0.22) || rich > 2 || sharp > (fits == 2 ? 2 : 4) || kicks > 4
        let heard = strong && waiting > 0 && (rising > 0.35 || rest > 0.55) && signs
        if dropped > 2, ahead.map({ $0 <= 0 }) ?? heard {
            (force, drops, dropped, rest, rising, waiting) = (max(tension, 0.5), drops + 1, 0, 0, 0, 0)
            (wide, slow) = (near, quick)
            count.part()
        } else if heard { (rest, rising, waiting) = (0, 0, 0) } // it is known that this is none
        climbing = rising > 0.5 ? climbing + pass : min(climbing, 0)
        patience -= pass
        if let ahead { expects = ahead > 0 && ahead < 3 } else if dropped == 0 || heard { expects = false } else if expects {
            expects = breath || rising > 0.25 && patience > 0
            if !expects { climbing = -4 }
        } else if breath || rising > 0.5 && (count.due.map { $0 < 3 } ?? (climbing > 2.5)) { (expects, patience) = (true, (count.due ?? 2) + 2) } // without a count the end of the run-up is a guess
        waiting = max(waiting - pass, 0)
        since = here ? 0 : since + pass
        if !away, waiting == 0 { ease(&rest, 0, 0.3) }
    }
    /// The silence was just here; and how long the bass that came back may still prove itself.
    private var breathed = false, waiting: Float = 0
    /// Seconds since the bass came back, and whether there was a rest just now.
    private var came: Float = 0, rested = false
    /// How loud the middle was before the bass came, and for how many steps it has been far above that.
    private var before: Float = -7, rich = 0
    /// How loud the bass was just before.
    private var under: Float = 0, armed = 0
    /// Kicks since the rest, and the time since the last of them.
    private var kicks = 0, gone: Float = 9
    /// Seconds of bass and of any sound so far, and for how many steps the cymbals have been louder than before.
    private var known: Float = 0, heard: Float = 0, sharp = 0
}
