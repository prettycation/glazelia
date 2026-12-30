'use strict'

const fs = require('node:fs')
const path = require('node:path')
const { norm } = require('./lx.cjs')

// A take is a sequence of separately annotated clips. Use one synthetic
// line per clip. Internal pauses consume time without inserting separators
// into the text. The start of the next clip's singing bounds this line.
function take(clips) {
    const lines = [], scored = []
    let clock = 0
    for (const { txt, word_durs } of clips) {
        if (!Array.isArray(txt) || !Array.isArray(word_durs) || txt.length !== word_durs.length)
            throw Error('Invalid GTSinger annotations')
        let words = '', at = 0
        const truth = []
        for (const [i, token] of txt.entries()) {
            const d = word_durs[i]
            if (!Number.isFinite(d) || d <= 0) throw Error('Invalid word duration')
            if (token !== '<AP>' && token !== '<SP>') {
                if (!words) at = clock
                else truth.push({ offset: words.length, ms: (clock - at) * 1000 })
                words += token
            }
            clock += d
        }
        if (!words) continue
        if (lines.length) lines.at(-1).span = at - lines.at(-1).at
        if (truth.length) scored.push({ i: lines.length, truth })
        lines.push({ at, words, span: 0 })
    }
    return { lines, scored, roman: [] }
}

function* fragments(track) {
    const text = track.lines.map(l => norm(l.words)).join('')
    for (let i = 0; i + 12 <= text.length; i++) yield text.slice(i, i + 12)
}

function external(root, tracks) {
    // Reject all takes of a title if any shares a title or 12-character
    // fragment with a validation/test track or one of its excluded versions.
    const titles = new Set(), blocked = new Set(), output = []
    for (const t of tracks) {
        if (t.split === 'train') continue
        if (t.name) titles.add(t.name)
        for (const part of fragments(t)) blocked.add(part)
    }
    for (const lang of ['Chinese', 'Japanese']) {
        const file = path.join(root, 'processed', lang, 'metadata.json')
        const takes = new Map(), excluded = new Set()
        for (const clip of JSON.parse(fs.readFileSync(file, 'utf8'))) {
            const parts = clip.item_name.split('#')
            if (parts.length !== 6 || !/^\d+$/.test(parts[5])) throw Error('Unknown clip ID format')
            const id = parts.slice(0, 5).join('#')
            if (!takes.has(id)) takes.set(id, { name: norm(parts[3]), clips: [] })
            takes.get(id).clips[Number(parts[5])] = clip
        }
        const items = []
        for (const { name, clips } of takes.values()) {
            const t = take(clips.filter(Boolean))
            if (titles.has(name) || Array.from(fragments(t)).some(p => blocked.has(p))) excluded.add(name)
            items.push({ ...t, name, lang })
        }
        const valid = items.filter(t => !excluded.has(t.name))
        if (!valid.length) throw Error('No usable ' + lang + ' annotations')
        console.log(lang, 'takes', valid.length, 'of', takes.size, 'excluded titles', excluded.size)
        output.push(...valid)
    }
    return output
}

module.exports = { external, take }
