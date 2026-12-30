.pragma library

function layout(lines, duration) {
    const result = []
    for (let index = 0; index < lines.length; index++) {
        const line = lines[index]
        if (!line.words.trim())
            continue
        const tokens = []
        for (const unit of line.units) {
            const text = unit.text
            const previous = tokens[tokens.length - 1]
            const joined = previous && !/\s$/.test(previous.text)
                && (/[A-Za-z0-9]['’\-]?$/.test(previous.text) && /^[A-Za-z0-9'’\-]/.test(text)
                    || /^[,.!?;:、。，！？；：]/.test(text))
            tokens.push({ text, start: line.at + unit.start, end: line.at + unit.end, joined, estimated: line.estimated })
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
        const count = line.count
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
        const sungEnd = Math.max(...tokens.map(token => token.end))
        const trackEnd = duration > start ? duration : Infinity
        const nextLine = lines[index + 1]
        const explicitBlank = line.estimated && nextLine && !nextLine.words.trim()
        const fadeStart = Math.min(trackEnd, sungEnd) + .55
        result.push({ start, fadeStart: explicitBlank ? Math.min(fadeStart, nextLine.at) : fadeStart, rows })
    }
    for (let index = 0; index + 1 < result.length; index++)
        result[index].fadeStart = Math.min(result[index].fadeStart, result[index + 1].start - .14)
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
