.pragma library
.import "LyricsTiming.js" as Timing

// Only count original, increasing timestamps inside the lyric. A line cue,
// whitespace and the renderer's interpolated display units carry no evidence.
function boundaries(line) {
    const units = line.timedUnits?.length ? line.timedUnits : line.characterUnits
    if (!units || units.length < 2)
        return 0
    let count = 0
    let last = -Infinity
    for (const unit of units) {
        if (!unit.text.trim())
            continue
        if (!Number.isFinite(unit.start) || !Number.isFinite(unit.end)
                || unit.start <= last || unit.end <= unit.start)
            return 0
        last = unit.start
        count++
    }
    return Math.max(0, count - 1)
}

function quality(lines, duration = 0, confident = true) {
    let rows = 0
    let eligible = 0
    let timed = 0
    let marks = 0
    let chars = 0
    let start = 0
    let end = 0
    for (const line of lines) {
        if (!line.words)
            continue
        if (!rows)
            start = line.at
        rows++
        chars += line.words.replace(/\s/g, "").length
        const count = boundaries(line)
        if (count || Timing.beats(line.words).length > 1)
            eligible++
        if (count)
            timed++
        marks += count
        const units = line.timedUnits?.length ? line.timedUnits : line.characterUnits
        const last = units?.[units.length - 1]
        end = Math.max(end, line.end || line.at, line.at + (last?.end || 0))
    }
    const coverage = eligible ? timed / eligible : 0
    return withDuration({ rows, chars, end, span: end - start, marks, coverage }, duration, confident)
}

// Reuse cue counts when the player refines its duration during playback.
function withDuration(sample, duration, confident) {
    const short = sample.rows < 2 || (duration > 0 && sample.end < duration * .6)
    return Object.assign({}, sample, { confident, short,
        complete: confident && !short && sample.coverage >= .8 })
}

function inRange(sample, duration) {
    return sample.chars > 0 && Number.isFinite(sample.end) && (!(duration > 0) || sample.end <= duration + 10)
}

function truncated(sample, reference) {
    return sample.span < reference.span * .6 || sample.chars < reference.chars * .5
}

// Keep the first usable fallback on ties. Compare the full recording before
// timing density so that a short word-timed excerpt cannot win on coverage.
function prefer(candidate, current) {
    if (!current?.chars)
        return true
    // A strong catalog match can still contain only a late excerpt.
    // Use the duration threshold to break ties when span and text disagree.
    const candidateCut = truncated(candidate, current)
    const currentCut = truncated(current, candidate)
    if (candidateCut !== currentCut)
        return currentCut
    if (candidate.short !== current.short)
        return !candidate.short
    if (candidateCut)
        return false
    if (candidate.confident !== current.confident)
        return candidate.confident
    if (candidate.end < current.end * .6)
        return false
    if (current.end < candidate.end * .6)
        return true
    if (candidate.complete !== current.complete)
        return candidate.complete
    return candidate.marks > current.marks && candidate.coverage >= current.coverage
        || candidate.marks === current.marks && candidate.coverage > current.coverage
}
