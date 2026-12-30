.pragma library

const segmenter = typeof Intl !== "undefined" && Intl.Segmenter ? new Intl.Segmenter() : null

function graphemes(text) {
    if (segmenter)
        return Array.from(segmenter.segment(text), entry => entry.segment)
    const result = []
    for (const ch of text) {
        const mark = /[\u0300-\u036f\u1ab0-\u1aff\u1dc0-\u1dff\u20d0-\u20ff\ufe00-\ufe0f\ufe20-\ufe2f\u3099\u309a]/.test(ch)
        const code = ch.codePointAt(0)
        if (result.length && (mark || code >= 0x1f3fb && code <= 0x1f3ff
                || ch === "\u200d" || result[result.length - 1].endsWith("\u200d")))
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

// A provider can time several CJK characters or words together. Preserve
// its boundaries, sharing the desktop's subdivision with the dashboard.
function splitTimed(units) {
    const result = []
    for (const unit of units) {
        const chunks = splitText(unit.text)
        const counts = chunks.map(text => graphemes(text.trim()).length)
        const total = counts.reduce((sum, count) => sum + count, 0)
        const span = Math.max(0, unit.end - unit.start)
        let cursor = 0
        for (let i = 0; i < chunks.length; i++) {
            if (!counts[i]) {
                if (result.length)
                    result[result.length - 1].text += chunks[i]
                continue
            }
            const start = unit.start + span * (cursor / total)
            cursor += counts[i]
            const end = cursor === total ? unit.end : unit.start + span * (cursor / total)
            result.push({ text: chunks[i], start, end })
        }
    }
    return result
}

// Keep words in cased alphabets together, including accented Latin and Cyrillic.
function wordLetter(ch) {
    return /[0-9]/.test(ch) || ch.toLowerCase() !== ch.toUpperCase()
}

// Keep display text intact. Attach spaces and punctuation to the preceding
// beat, and keep small kana with their base (きょ, but きょ + う).
function beats(words) {
    if (!words.trim())
        return []
    const japanese = /[ぁ-ゖァ-ヺ]/.test(words)
    const result = []
    let prefix = ""
    for (const ch of graphemes(words)) {
        const last = result[result.length - 1]
        if (last && (/[ぁぃぅぇぉゃゅょァィゥェォャュョ]/.test(ch) && /[ぁ-ゖァ-ヺ]$/.test(last.text)
                || wordLetter(ch) && wordLetter(last.text.replace(/['’\-]$/, "").slice(-1)))) {
            last.text += ch
        } else if (/^[\s.,!?;:'"’“”()\[\]…、。，！？：；「」『』（）・〜～—\-]/.test(ch)) {
            if (last)
                last.text += ch
            else
                prefix += ch
        } else {
            const kanji = japanese && /[\u4e00-\u9fff々]/.test(ch)
            result.push({ text: prefix + ch, kanji, weight: kanji ? 1.65 : 1 })
            prefix = ""
        }
    }
    if (prefix)
        result.push({ text: prefix, weight: 1 })
    for (const beat of result) {
        const latin = beat.text.toLowerCase().replace(/[^a-z]/g, "")
        if (latin)
            beat.weight = Math.max(1, (latin.replace(/([^aeiou])e$/, "$1").match(/[aeiouy]+/g) || []).length)
    }
    return result
}

// Vowel anchors let us align an unspaced reading without a kanji dictionary.
// A moraic nasal and a doubled consonant each take one slot.
function vowel(text) {
    const kana = text.match(/[ぁ-ゖァ-ヺー]/g)
    if (!kana)
        return ""
    const code = kana[kana.length - 1].charCodeAt(0)
    const ch = String.fromCharCode(code >= 0x30a1 ? code - 0x60 : code)
    if ("あかがさざただなはばぱまやらわぁゃ".includes(ch)) return "a"
    if ("いきぎしじちぢにひびぴみりぃ".includes(ch)) return "i"
    if ("うくぐすずつづぬふぶぷむゆるぅゅゔ".includes(ch)) return "u"
    if ("えけげせぜてでねへべぺめれぇ".includes(ch)) return "e"
    if ("おこごそぞとどのほぼぽもよろをぉょ".includes(ch)) return "o"
    return ch === "ん" ? "n" : ch === "っ" ? "q" : "*"
}

function applyReading(parts, reading) {
    if (!reading || reading.length > 1024 || parts.length > 96 || !parts.some(p => p.kanji))
        return
    const letters = reading.toLowerCase().replace(/ā/g, "aa").replace(/ī/g, "ii")
        .replace(/ū/g, "uu").replace(/ē/g, "ee").replace(/ō/g, "ou")
    const sounds = letters.replace(/([bcdfghjklmpqrstvwxyz])(?=\1)/g, "q")
        .replace(/n(?=[aiueoy])/g, "").replace(/[^aiueonq]/g, "")
    if (sounds.length < parts.length || sounds.length > parts.length * 3)
        return

    // Each kana consumes one sound. Try 1..4 per kanji, preferring shorter
    // readings when several alignments fit. Reject unreliable anchors.
    const steps = [[{ cost: 0 }]]
    let anchors = 0
    for (const part of parts) {
        const target = part.kanji ? "" : vowel(part.text)
        if (!target && !part.kanji)
            return
        if (target && target !== "*")
            anchors++
        const prev = steps[steps.length - 1]
        const next = []
        for (let i = 0; i < prev.length; i++) {
            if (!prev[i])
                continue
            for (let size = 1; size <= (part.kanji ? 4 : 1) && i + size <= sounds.length; size++) {
                const cost = prev[i].cost + (part.kanji ? .06 * Math.pow(size - 1.65, 2)
                    : target === "*" || target === sounds[i] ? 0 : 1)
                if (!next[i + size] || cost < next[i + size].cost)
                    next[i + size] = { cost, size }
            }
        }
        steps.push(next)
    }
    let cursor = sounds.length
    const end = steps[parts.length][cursor]
    if (!anchors || !end || end.cost > .24 * anchors + .12)
        return
    for (let i = parts.length - 1; i >= 0; i--) {
        const size = steps[i + 1][cursor].size
        if (parts[i].kanji)
            parts[i].weight = .25 * parts[i].weight + .75 * size
        cursor -= size
    }
}

// Local seconds per beat. Give nearby lines more influence, and keep one
// instrumental break or abnormally short cue from setting the pace.
function localPace(rows, index) {
    const rates = []
    let total = 0
    for (const direction of [-1, 1]) {
        let distance = 0
        for (let i = index + direction; rows[i] && distance < 5; i += direction) {
            const row = rows[i]
            if (!row.total)
                continue
            distance++
            const pace = row.gap / row.total
            if (row.total < 4 || row.gap > 12 || pace < .1 || pace > 1.2)
                continue
            const weight = 6 - distance
            total += weight
            rates.push({ pace, weight })
        }
    }
    rates.sort((a, b) => a.pace - b.pace)
    // A moderately slow local pace leaves room for sustained syllables.
    total *= .65
    for (const rate of rates) {
        total -= rate.weight
        if (total <= 0)
            return rate.pace
    }
    return .25
}

function estimate(row, pace, remaining) {
    // Allow a little rubato, but don't stretch the last word across a break.
    const limit = row.gap > 0 ? row.gap : Infinity
    const expected = row.total * pace
    const span = Math.min(remaining, limit, expected * 1.1, limit * .4 + expected * .6)
    let cursor = 0
    return row.parts.map(part => {
        const start = span * (cursor / row.total)
        cursor += part.weight
        return { text: part.text, start, end: span * (cursor / row.total) }
    })
}

function displayRow(line) {
    const row = {
        at: line.at, words: line.words,
        gap: line.end > line.at ? Math.min(line.end - line.at, line.span || Infinity) : line.span || 0,
        units: line.timedUnits?.length ? line.timedUnits : line.characterUnits
    }
    // A single cue covering the entire line supplies no internal word boundaries.
    // Keep delayed starts and partial spans, even if the parser joined their text.
    if (row.units?.length === 1 && !line.partialTiming) {
        const unit = row.units[0]
        if (unit.start === 0 && unit.end > 0 && unit.text.trim() === line.words.trim()) {
            row.parts = beats(line.words)
            if (row.parts.length > 1) {
                if (!line.openEnd)
                    row.gap = Math.min(row.gap || Infinity, unit.end, line.cueDuration || Infinity)
                row.units = []
            }
        }
    }
    return row
}

function weighLines(rows, readings) {
    let r = 0
    rows.forEach((line, index) => {
        const parts = line.parts || beats(line.words)
        while (r + 1 < readings.length && Math.abs(readings[r + 1].at - line.at) < Math.abs(readings[r].at - line.at))
            r++
        if (readings[r]) {
            const delta = Math.abs(readings[r].at - line.at)
            if (delta <= .15 && (!rows[index - 1] || Math.abs(readings[r].at - rows[index - 1].at) > delta)
                    && (!rows[index + 1] || Math.abs(readings[r].at - rows[index + 1].at) > delta))
                applyReading(parts, readings[r].words)
        }
        // Spaces are ordinary word separators in Latin text.
        const spacedPhrases = /[\u3040-\u30ff\u3400-\u9fff]/.test(line.words)
        let total = 0
        for (let i = 0; i < parts.length; i++) {
            const part = parts[i]
            if (i === parts.length - 1)
                part.weight += 2
            else if (/[,.!?;:…、。，！？：；]/.test(part.text))
                part.weight += 3
            else if (spacedPhrases && /\s/.test(part.text))
                part.weight += .5
            total += part.weight
        }
        line.parts = parts
        line.total = total
    })
}

// One output bias and 12 rows of [output weight, bias, 31 input weights].
// Parse once in LyricsStore. A missing or incompatible model disables refinement.
function parseModel(raw) {
    if (!raw || raw.length > 16384)
        return null
    try {
        const model = JSON.parse(raw)
        const valid = x => Number.isFinite(x) && Math.abs(x) <= 32
        if (Array.isArray(model) && model.length === 13 && valid(model[0])
                && model.slice(1).every(row => Array.isArray(row) && row.length === 33 && row.every(valid)))
            return model
    } catch (_) {
        // An invalid optional setting must not interrupt playback.
    }
    return null
}

function rateRatio(value, reference) {
    return Math.max(-2, Math.min(2, Math.log(value / reference)))
}

// Cache tempo and duplicate line lengths once for the whole song.
function songRhythm(rows) {
    const gaps = new Map()
    const rates = []
    for (const row of rows) {
        if (!row.total || !(row.gap > 0))
            continue
        if (row.total >= 4 && row.gap < 12)
            rates.push(row.gap / row.total)
        const pair = gaps.get(row.words) || [Infinity, Infinity]
        if (row.gap < pair[0]) {
            pair[1] = pair[0]
            pair[0] = row.gap
        } else if (row.gap < pair[1]) {
            pair[1] = row.gap
        }
        gaps.set(row.words, pair)
    }
    rates.sort((a, b) => a - b)
    return { typical: rates[Math.floor(rates.length / 2)], gaps }
}

function rhythm(rows, index, pace, song) {
    const row = rows[index]
    const gap = row.gap
    const typical = song.typical || pace
    const pair = song.gaps.get(row.words)
    const repeated = pair[1] < Infinity
    const repeat = repeated ? pair[pair[0] === gap ? 1 : 0] : gap
    const features = [
        rateRatio(gap, row.total * pace), rateRatio(gap, 3),
        rateRatio(row.total, 12), rateRatio(pace, .25), rateRatio(typical, .25),
        rateRatio(gap, repeat), repeated ? 1 : 0,
        /[ぁ-ゖァ-ヺ]/.test(row.words) ? 1 : 0,
        /[\u3400-\u9fff]/.test(row.words) ? 1 : 0
    ]
    for (const step of [-1, 1, -2, 2]) {
        const near = rows[index + step]
        const known = near && near.gap > 0 && near.total > 0
        features.push(known ? rateRatio(near.gap / near.total, pace) : 0,
                      known ? rateRatio(near.gap, gap) : 0)
    }
    return features
}

// The trainer uses these same 17 line features and 14 prefix/suffix features.
function onsetFeatures(rows, index, pace, song, visit) {
    const row = rows[index]
    const features = rhythm(rows, index, pace, song)
    let spaces = 0, punctuation = 0, short = 0, latin = 0
    for (const part of row.parts) {
        if (/\s/.test(part.text)) spaces++
        if (/[,.!?;:…、。，！？：；]/.test(part.text)) punctuation++
        if (/[っッんンー]/.test(part.text)) short++
        if (/[a-z]/i.test(part.text)) latin++
    }
    let cursor = 0, ws = 0, marks = 0, kana = 0, words = 0
    const count = row.parts.length
    for (let i = 1; i < count; i++) {
        const prev = row.parts[i - 1]
        cursor += prev.weight
        if (/\s/.test(prev.text)) ws++
        if (/[,.!?;:…、。，！？：；]/.test(prev.text)) marks++
        if (/[っッんンー]/.test(prev.text)) kana++
        if (/[a-z]/i.test(prev.text)) words++
        const fraction = cursor / row.total
        visit(i, features.concat([
            fraction, i / count, 1 / i, 1 / (count - i),
            ws / i, (spaces - ws) / (count - i),
            marks / i, (punctuation - marks) / (count - i),
            kana / i, (short - kana) / (count - i),
            words / i, (latin - words) / (count - i),
            cursor / i - 1, (row.total - 2 - cursor) / (count - i) - 1
        ]))
    }
}

function predict(features, onsetModel) {
    let result = onsetModel[0]
    for (let i = 1; i < onsetModel.length; i++) {
        const neuron = onsetModel[i]
        let value = neuron[1]
        for (let k = 0; k < features.length; k++)
            value += features[k] * neuron[k + 2]
        result += neuron[0] * Math.tanh(value)
    }
    return result
}

function refine(rows, index, pace, remaining, units, song, onsetModel) {
    const row = rows[index]
    if (!onsetModel || units.length < 4 || units.length > 96
            || !Number.isFinite(row.gap) || Math.min(row.gap, remaining) < .35)
        return units
    const span = units[units.length - 1].end
    const limit = Math.min(row.gap, remaining, 2 * row.total * pace)
    // Reserve time for every remaining unit even when predictions cross.
    const reserve = span * .2 / row.total
    onsetFeatures(rows, index, pace, song, (i, features) => {
        const target = units[i].start * Math.exp(Math.max(-1, Math.min(1, predict(features, onsetModel))))
        const upper = limit - reserve * (units.length - i)
        const at = Math.min(upper, Math.max(units[i - 1].start + reserve, target))
        units[i - 1].end = at
        units[i].start = at
    })
    const last = units[units.length - 1]
    last.end = Math.min(limit, Math.max(span, last.start + reserve))
    return units
}

// Called on track/lyric changes only. Don't write guesses into the provider
// cache or let them count as genuine timing during an asynchronous upgrade.
function prepare(lines, readings, duration, onsetModel) {
    const rows = lines.map(displayRow)
    if (rows.some(row => row.words && !row.units?.length))
        weighLines(rows, readings)

    const song = onsetModel && rows.some(row => row.total) ? songRhythm(rows) : null
    return rows.map((row, i) => {
        const { at, words } = row
        const estimated = !!row.total && !row.units?.length
        const remaining = duration > at ? duration - at : Infinity
        const pace = estimated ? localPace(rows, i) : 0
        const units = estimated ? refine(rows, i, pace, remaining, estimate(row, pace, remaining), song, onsetModel)
                                : splitTimed(row.units || [])
        const count = graphemes(words.replace(/\s/g, "")).length
        return { at, words, estimated, units, count }
    })
}
