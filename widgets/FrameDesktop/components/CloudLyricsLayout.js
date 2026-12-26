.pragma library

function graphemes(text) {
    if (typeof Intl !== "undefined" && Intl.Segmenter)
        return Array.from(new Intl.Segmenter().segment(text), entry => entry.segment)
    const result = []
    for (const ch of Array.from(text)) {
        const mark = /[\u0300-\u036f\u1ab0-\u1aff\u1dc0-\u1dff\u20d0-\u20ff\ufe00-\ufe0f\ufe20-\ufe2f\u3099\u309a]/.test(ch)
        if (result.length && (mark || ch === "\u200d" || result[result.length - 1].endsWith("\u200d")))
            result[result.length - 1] += ch
        else
            result.push(ch)
    }
    return result
}

function splitText(text) {
    const chunks = []
    let word = ""
    for (const ch of graphemes(text)) {
        const code = ch.codePointAt(0)
        const cjk = code >= 0x2e80 && code <= 0x9fff || code >= 0xac00 && code <= 0xd7af
            || code >= 0xf900 && code <= 0xfaff || code >= 0x20000 && code <= 0x323af
        const punctuation = /^[、。，！？；：]/.test(ch)
        if (cjk && !punctuation) {
            if (word)
                chunks.push(word)
            chunks.push(ch)
            word = ""
        } else if (/^\s+$/.test(ch) || punctuation) {
            if (word) {
                chunks.push(word + ch)
                word = ""
            } else if (chunks.length) {
                chunks[chunks.length - 1] += ch
            } else {
                chunks.push(ch)
            }
        } else {
            word += ch
        }
    }
    if (word)
        chunks.push(word)
    return chunks
}

function estimatedUnits(line) {
    const words = splitText(line.words)
    const weights = words.map(word => !/^[\s.,!?;:、。，！？；：]*$/.test(word) ? Math.sqrt(graphemes(word.trim()).length) : 0)
    const total = weights.reduce((sum, weight) => sum + weight, 0) || 1
    const span = Math.min(line.span > 0 ? line.span * .92 : 4, 2 + total * .24)
    let elapsed = 0
    return words.map((text, index) => {
        const start = elapsed
        elapsed += span * weights[index] / total
        return { text, start, end: elapsed }
    })
}

function layout(lines, duration) {
    const result = []
    for (const line of lines) {
        if (!line.words.trim())
            continue
        const timed = line.timedUnits?.length ? line.timedUnits : line.characterUnits
        const units = timed?.length ? timed : estimatedUnits(line)
        const tokens = []
        for (const unit of units) {
            const words = splitText(unit.text)
            const counts = words.map(word => graphemes(word.trim()).length)
            const total = counts.reduce((sum, count) => sum + count, 0)
            let cursor = 0
            for (let i = 0; i < words.length; i++) {
                if (!counts[i]) {
                    if (tokens.length)
                        tokens[tokens.length - 1].text += words[i]
                    continue
                }
                const span = Math.max(0, unit.end - unit.start)
                const start = line.at + unit.start + span * cursor / total
                cursor += counts[i]
                const end = line.at + unit.start + span * cursor / total
                const text = words[i]
                const previous = tokens[tokens.length - 1]
                const joined = previous && !/\s$/.test(previous.text)
                    && (/[A-Za-z0-9]['’\-]?$/.test(previous.text) && /^[A-Za-z0-9'’\-]/.test(text)
                        || /^[,.!?;:、。，！？；：]/.test(text))
                tokens.push({ text, start, end, joined, letters: graphemes(text.replace(/\s+$/, "")), count: counts[i] })
            }
        }
        if (!tokens.length)
            continue
        const groups = []
        for (const token of tokens) {
            if (token.joined && groups.length)
                groups[groups.length - 1].push(token)
            else
                groups.push([token])
        }
        const rows = []
        const count = tokens.reduce((sum, token) => sum + token.count, 0)
        const rowCount = Math.min(groups.length, count <= 4 ? 1 : count <= 10 ? 3 : 4)
        let cursor = 0
        for (let row = 0; row < rowCount; row++) {
            const remainingRows = rowCount - row
            const remainingGroups = groups.length - cursor
            const length = remainingRows === 1 ? remainingGroups
                : Math.min(remainingGroups - remainingRows + 1,
                           Math.max(1, Math.round(remainingGroups / remainingRows * (row % 2 ? .82 : 1.22))))
            rows.push(groups.slice(cursor, cursor + length).reduce((all, group) => all.concat(group), []))
            cursor += length
        }
        const start = Math.min(line.at, tokens[0].start)
        const end = Math.max(...tokens.map(token => token.end))
        result.push({ start, end: duration > start ? Math.min(duration, end) : end, rows, timed: !!timed?.length })
    }
    return result
}

function currentIndex(scene, time) {
    let low = 0
    let high = scene.length
    while (low < high) {
        const mid = (low + high) >> 1
        if (scene[mid].start <= time + .14)
            low = mid + 1
        else
            high = mid
    }
    return low - 1
}

function sweep(token, time, advances) {
    if (time < token.start)
        return 0
    if (time >= token.end)
        return advances[advances.length - 1]
    const portion = (time - token.start) / (token.end - token.start) * (advances.length - 1)
    const index = Math.floor(portion)
    return advances[index] + (advances[index + 1] - advances[index]) * (portion - index)
}
