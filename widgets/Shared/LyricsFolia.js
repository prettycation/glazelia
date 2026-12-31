.pragma library
.import "LyricsMatch.js" as Match

// Folia Desktop v1 returns the current song, not the result of a song query.
// See https://github.com/chthollyphile/folia-major/blob/345a61e5d58bcd9494c9e4443647742aecf493b2/docs/lyric-api.md
function text(value) {
    return typeof value === "string" ? value.trim() : ""
}

function nativeUnits(row, words) {
    const units = []
    if (!Array.isArray(row.words))
        return units
    for (const word of row.words) {
        if (typeof word?.text !== "string")
            return []
        const previous = units[units.length - 1]
        if (!word.text.trim()) {
            if (previous)
                previous.text += word.text
            continue
        }
        if (!Number.isFinite(word.startTime) || !Number.isFinite(word.endTime)
                || word.startTime >= row.endTime || word.endTime <= word.startTime)
            return []
        const start = word.startTime - row.startTime
        if (start < 0 || (previous && start <= previous.start))
            return []
        units.push({ text: word.text, start, end: Math.min(word.endTime, row.endTime) - row.startTime })
    }
    // The dashboard indexes the full line by the concatenated token lengths.
    return units.map(unit => unit.text).join("").trim() === words ? units : []
}

function parse(data, duration) {
    const artist = text(data?.artist)
    const title = Match.songTitle(text(data?.title), artist)
    const artists = Match.credits(artist)
    if (!Match.key(title) || !artists.length || !Array.isArray(data.lines))
        return null
    // Earlier v1 builds had no clipStartMs. Words use absolute song seconds.
    const clip = data.clipStartMs === undefined ? 0 : data.clipStartMs
    if (!Number.isFinite(data.offset) || !Number.isFinite(clip) || clip < 0)
        return null
    const shift = (data.offset - clip) / 1000
    // Only a positive clip origin identifies a preview. A full song must
    // still pass the store's duration check with its original end time.
    const limit = clip > 0 && Number.isFinite(duration) && duration > 0 ? duration : Infinity
    const song = { title, artists, album: "", duration: 0 }
    const lines = []
    const translation = []
    const romanization = []
    for (const row of data.lines) {
        let words = text(row?.text)
        // Folia inserts six individually timed dots during instrumental breaks.
        if (!words || words === "......" || !Number.isFinite(row.startTime) || !Number.isFinite(row.endTime))
            continue
        const at = row.startTime + shift
        const end = Math.min(row.endTime + shift, limit)
        if (!Number.isFinite(at) || !Number.isFinite(end) || end <= at || end <= 0)
            continue
        // Even a line-only source has a synthesized words array in this API.
        const timedUnits = data.wordByWord === true ? nativeUnits(row, words) : []
        if (timedUnits.length && row.endTime + shift > limit) {
            // Keep the visible prefix in sync with its relative word cues.
            while (timedUnits.length && at + timedUnits[timedUnits.length - 1].start >= limit)
                timedUnits.pop()
            if (!timedUnits.length)
                continue
            for (const unit of timedUnits)
                unit.end = Math.min(unit.end, limit - at)
            words = timedUnits.map(unit => unit.text).join("").trim()
        }
        lines.push({ at, end, words, timedUnits, characterUnits: [] })
        if (text(row.translation))
            translation.push({ at, end, words: text(row.translation), timedUnits: [], characterUnits: [] })
        if (text(row.romanization))
            romanization.push({ at, end, words: text(row.romanization), timedUnits: [], characterUnits: [] })
    }
    return lines.length ? { song, lines, translation, romanization } : null
}
