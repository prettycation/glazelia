.pragma library

// AMLL uses absolute timestamps even for spans nested inside a timed paragraph.
function seconds(value) {
    const clock = /^(?:(?:(\d+):)?(\d+):)?(\d+(?:\.\d+)?)(ms|s)?$/.exec(value)
    if (!clock || (clock[2] && clock[4]))
        return NaN
    if (clock[4] === "ms")
        return Number(clock[3]) / 1000
    return Number(clock[1] || 0) * 3600 + Number(clock[2] || 0) * 60 + Number(clock[3])
}

function decode(value) {
    const entities = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" }
    return value.replace(/&(amp|lt|gt|quot|apos|#\d+|#x[\da-fA-F]+);/g, (raw, key) => {
        if (key[0] !== "#")
            return entities[key]
        const point = key[1] === "x" ? parseInt(key.slice(2), 16) : Number(key.slice(1))
        return point <= 0x10ffff && !(point >= 0xd800 && point <= 0xdfff) ? String.fromCodePoint(point) : raw
    })
}

// Read only the lead vocal. Never resolve external entities or interpret markup as code.
function parseTtml(text) {
    if (!text || text.length > 1024 * 1024)
        return []
    const lines = []
    const stack = [{}]
    const tokens = /<([^<>]*)>|([^<]+)/g
    let line = null
    let paragraphEnd = 0
    let untimedText = false
    let token
    while ((token = tokens.exec(text)) !== null) {
        const parent = stack[stack.length - 1]
        if (token[2]) {
            if (!line || parent.skip || (/[\r\n]/.test(token[2]) && !token[2].trim()))
                continue
            const value = decode(token[2])
            const units = line.timedUnits
            if (!parent.unit && value.trim())
                untimedText = true
            // A space between two spans belongs to the previous word. Keep an untimed prefix too.
            if (parent.unit && !parent.unit.text) {
                parent.unit.text = units.length ? "" : line.words
                units.push(parent.unit)
            }
            if (units.length)
                units[units.length - 1].text += value
            line.words += value
            continue
        }
        const tag = token[1]
        if (tag.startsWith("!") || tag.startsWith("?") || tag.endsWith("/"))
            continue
        const name = /^(\/?)(?:[\w-]+:)?([\w-]+)/.exec(tag)
        if (!name || stack.length > 64)
            return []
        const kind = name[2]
        if (name[1]) {
            if (parent.kind !== kind)
                return []
            if (kind === "p" && line) {
                line.words = line.words.trim()
                if (line.timedUnits.length === 1) {
                    if (untimedText)
                        line.partialTiming = true
                    if (paragraphEnd > line.at && paragraphEnd < line.end)
                        line.cueDuration = paragraphEnd - line.at
                }
                if (line.words)
                    lines.push(line)
                line = null
            }
            stack.pop()
            continue
        }
        const skip = parent.skip || kind === "head"
            || /\brole\s*=\s*["']x-(?:translation|roman|romanization|bg)["']/.test(tag)
            || /\bruby\s*=\s*["'](?:text|textContainer|delimiter)["']/.test(tag)
        const frame = { kind, skip, unit: parent.unit }
        stack.push(frame)
        if (skip)
            continue
        const at = seconds(/\bbegin\s*=\s*["']([^"']+)["']/.exec(tag)?.[1])
        if (kind === "p" && Number.isFinite(at)) {
            const end = seconds(/\bend\s*=\s*["']([^"']+)["']/.exec(tag)?.[1])
            line = { at, end: end > at ? end : at, words: "", timedUnits: [], characterUnits: [] }
            paragraphEnd = line.end
            untimedText = false
        } else if (kind === "span" && line && at >= line.at) {
            const end = seconds(/\bend\s*=\s*["']([^"']+)["']/.exec(tag)?.[1])
            if (Number.isFinite(end) && end > at) {
                frame.unit = { text: "", start: at - line.at, end: end - line.at }
                line.end = Math.max(line.end, end)
            }
        }
    }
    return stack.length === 1 ? lines : []
}

function fits(lines, duration, searched, current) {
    if (!lines.length)
        return false
    const end = lines.reduce((latest, line) => Math.max(latest, line.end || line.at), 0)
    if (duration > 0 && (end > duration + 10 || (searched && end < duration * 0.6)))
        return false
    // A truncated TTML response must not replace a full set of timed rows.
    const previousEnd = current.reduce((latest, line) => line.words ? Math.max(latest, line.at) : latest, 0)
    return end >= previousEnd * 0.6
}
