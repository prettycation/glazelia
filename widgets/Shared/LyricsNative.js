.pragma library
.import "LyricsTtml.js" as Ttml

// KRC puts relative times before each word. QRC puts absolute times after it.
// Both the line origin and its offset are in milliseconds.
function parseRow(body, origin, duration, offset, krc) {
    const parts = body.split(krc ? /<(-?\d+),(-?\d+),\d+>/ : /\((-?\d+),(-?\d+)\)/)
    const units = []
    let words = parts[0]
    let valid = !(krc ? parts[0] : parts[parts.length - 1]).trim()
    for (let i = 1; i < parts.length; i += 3) {
        words += parts[i + 2]
        const text = krc ? parts[i + 2] : parts[i - 1]
        const previous = units[units.length - 1]
        if (!text.trim()) {
            if (previous)
                previous.text += text
            continue
        }
        const start = Number(parts[i]) - (krc ? 0 : origin)
        const length = Number(parts[i + 1])
        if (start < 0 || start >= duration || !Number.isSafeInteger(length) || length <= 0
                || (previous && start / 1000 <= previous.start))
            valid = false
        units.push({ text, start: start / 1000, end: Math.min(duration, start + length) / 1000 })
    }
    // A broken timestamp should lose the timing, never the rest of the line.
    return { at: (origin + offset) / 1000, end: (origin + offset + duration) / 1000,
        words: words.trim(), timedUnits: valid ? units : [], characterUnits: [] }
}

function readLanguage(track, encoded) {
    let content
    try {
        content = JSON.parse(Qt.atob(encoded))?.content
    } catch (error) {
        return
    }
    if (!Array.isArray(content))
        return
    // Romanization can omit empty instrumental cues. Only align unambiguous rows.
    const vocals = track.lines.filter(line => line.words)
    for (const item of content) {
        const rows = item?.lyricContent
        if (!Array.isArray(rows) || (item.type !== 0 && item.type !== 1))
            continue
        const source = rows.length === track.lines.length ? track.lines : vocals
        const target = item.type === 0 ? track.romanization : track.translation
        if (rows.length !== source.length || target.length)
            continue
        rows.forEach((row, index) => {
            if (!Array.isArray(row) || !row.every(value => typeof value === "string"))
                return
            const words = item.type === 0 ? row.map(value => value.trim()).filter(Boolean).join(" ") : row.join("").trim()
            const { at, end } = source[index]
            if (words)
                target.push({ at, end, words, timedUnits: [], characterUnits: [] })
        })
    }
}

function parse(text, krc) {
    const track = { lines: [], translation: [], romanization: [] }
    if (typeof text !== "string" || text.length > 1024 * 1024)
        return track
    if (!krc && /^\s*</.test(text)) {
        const attribute = /\bLyricContent\s*=\s*(?:"([^"]*)"|'([^']*)')/.exec(text)
        if (!attribute)
            return track
        text = Ttml.decode(attribute[1] ?? attribute[2])
    }
    // Keep whitespace inside one physical row, even on files with many blank lines.
    const offset = Number(/^[^\S\r\n]*\[offset:\s*([+-]?\d+)\s*\]/im.exec(text)?.[1] || 0)
    if (!Number.isSafeInteger(offset))
        return track
    for (const raw of text.split(/\r\n?|\n/)) {
        const match = /^\s*\[(\d+),(\d+)\](.*)$/.exec(raw)
        if (!match)
            continue
        const origin = Number(match[1])
        const duration = Number(match[2])
        if (!duration || !Number.isSafeInteger(origin + duration) || !Number.isSafeInteger(origin + duration + offset))
            continue
        track.lines.push(parseRow(match[3], origin, duration, offset, krc))
    }
    const language = krc && /^[^\S\r\n]*\[language:\s*([A-Za-z0-9+/=]+)\s*\]/im.exec(text)
    if (language && track.lines.length)
        readLanguage(track, language[1])
    return track
}

function parseQrc(text) {
    return parse(text, false)
}

function parseKrc(text) {
    return parse(text, true)
}
