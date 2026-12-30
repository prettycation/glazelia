'use strict'

const { createHash } = require('node:crypto')

function norm(text) {
    return text.normalize('NFKC').toLowerCase().replace(/[^\p{Letter}\p{Number}]/gu, '')
}

function decode(value) {
    if (!value) return ''
    const raw = /^\s*\[\d+:\d+/m.test(value) ? value : Buffer.from(value, 'base64').toString('utf8')
    return raw.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n')
}

// Do not feed the number of word tokens, times or boundaries to any predictor.
// Keep punctuation, all interior whitespace and explicit blank cues.
function readLines(text, keepTruth) {
    const rows = new Map()
    const shift = Number(text.match(/^\[offset:\s*([+-]?\d+)\]/im)?.[1] || 0)
    for (const raw of text.split('\n')) {
        const parts = /^\s*((?:\[\d+:\d{1,2}(?:[.:]\d+)?\])+)(.*)$/.exec(raw)
        if (!parts) continue
        const body = parts[2]
        const marks = []
        let plain = ''
        let cursor = 0
        let invalid = false
        for (const token of body.matchAll(/<(\d+),(\d+)(?:,\d+)?>([^<]*)/g)) {
            if (cursor !== token.index) invalid = true
            const first = token[3].search(/[\p{Letter}\p{Number}]/u)
            if (first >= 0 && keepTruth)
                marks.push({ offset: plain.length + first, ms: +token[1], length: +token[2] })
            plain += token[3]
            cursor = token.index + token[0].length
        }
        if (cursor !== body.length) invalid = true
        const displayed = invalid ? body.replace(/<[\d:.,]+>|\[\d+:\d+(?:[.:]\d+)?\]|\(\d+,\d+,\d+\)/g, '') : plain
        const words = displayed.trim()
        const leading = displayed.length - displayed.trimStart().length
        for (const mark of marks) mark.offset -= leading
        for (const t of parts[1].matchAll(/\[(\d+):(\d{1,2}(?:[.:]\d+)?)\]/g)) {
            const ms = Math.round(+t[1] * 60000 + Number(t[2].replace(':', '.')) * 1000) + shift
            if (!Number.isSafeInteger(ms)) continue
            const prev = rows.get(ms)
            if (prev) {
                if (prev.words !== words) prev.invalid = true
            } else rows.set(ms, { ms, words, marks, invalid })
        }
    }
    const ordered = Array.from(rows.values()).sort((a, b) => a.ms - b.ms)
    const lines = ordered.map(({ ms, words }, i) => ({
        at: ms / 1000, words,
        span: i + 1 < ordered.length ? (ordered[i + 1].ms - ms) / 1000 : 0
    }))
    return { lines, ordered }
}

function parseTrack(text) {
    const { lines, ordered } = readLines(text, true)
    const scored = []
    for (const [i, { ms, words, marks, invalid }] of ordered.entries()) {
        if (!words || invalid || words.includes('\uFFFD') || marks.length < 2) continue
        const gap = ordered[i + 1] ? ordered[i + 1].ms - ms : Infinity
        // A held syllable can end after the next line, but its onset must precede it.
        if (marks.some((m, j) => m.length <= 0 || m.length > 30000 || m.ms > 60000 ||
            m.ms >= gap || (j && m.ms <= marks[j - 1].ms))) continue
        scored.push({ i, truth: marks.slice(1) })
    }
    return scored.length >= 5 ? { lines, scored } : null
}

// Keep the original every-fifth-track evaluation set. Group possible covers,
// alternate editions and partial matches before choosing validation tracks.
function split(tracks) {
    const parent = tracks.map((_, i) => i)
    function find(i) {
        while (i !== parent[i]) {
            parent[i] = parent[parent[i]]
            i = parent[i]
        }
        return i
    }
    function unite(i, j) {
        parent[find(j)] = find(i)
    }

    const titles = new Map(), whole = new Map(), chunks = new Map()
    for (const [i, track] of tracks.entries()) {
        const text = track.lines.map(line => norm(line.words)).join('')
        track.key = createHash('sha256').update(text).digest('hex')
        if (track.name?.length >= 2) {
            if (titles.has(track.name)) unite(i, titles.get(track.name))
            titles.set(track.name, i)
        }
        if (whole.has(text)) unite(i, whole.get(text))
        whole.set(text, i)

        // Require 18 distinct shared 12-character substrings ignoring line breaks.
        const counts = new Map(), seen = new Set()
        for (let k = 0; k <= text.length - 12; k++) {
            const part = text.slice(k, k + 12)
            if (seen.has(part)) continue
            seen.add(part)
            if (!chunks.has(part)) chunks.set(part, [])
            const matches = chunks.get(part)
            for (const j of matches) {
                const count = (counts.get(j) || 0) + 1
                if (count === 18) unite(i, j)
                counts.set(j, count)
            }
            matches.push(i)
        }
    }
    tracks.forEach((track, i) => { track.cluster = find(i) })
    const held = new Set(tracks.filter(track => track.test).map(track => track.cluster))
    for (const track of tracks) {
        const hash = tracks[track.cluster].key
        if (track.test) track.split = 'test'
        else if (held.has(track.cluster)) track.split = 'excluded'
        else track.split = parseInt(hash.slice(0, 6), 16) % 6 === 0 ? 'validation' : 'train'
    }
}

function local(file) {
    const { DatabaseSync } = require('node:sqlite')
    const db = new DatabaseSync(file, { readOnly: true })
    const tracks = [], seen = new Set()
    try {
        const titles = new Map()
        for (const row of db.prepare('SELECT DISTINCT id, name FROM my_list_music_info').iterate())
            titles.set(row.id, norm((row.name || '').replace(/[(（\[【].*$/u, '')))
        const rows = db.prepare(`
            SELECT l.id, l.text AS original, r.text AS aux FROM lyric l
            LEFT JOIN lyric r ON r.id = l.id AND r.type = 'rlyric' AND r.source = 'raw'
            WHERE l.source = 'raw' AND l.type = 'lxlyric' ORDER BY l.rowid
        `)
        for (const row of rows.iterate()) {
            const text = decode(row.original)
            if (!text.trim() || seen.has(text)) continue
            seen.add(text)
            const track = parseTrack(text)
            if (!track) continue
            track.roman = readLines(decode(row.aux), false).lines
            track.name = titles.get(row.id)
            track.test = tracks.length % 5 === 4
            tracks.push(track)
        }
    } finally {
        db.close()
    }
    split(tracks)
    return tracks
}

module.exports = { local, norm }
