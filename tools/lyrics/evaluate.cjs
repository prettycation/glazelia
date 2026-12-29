'use strict'

const fs = require('node:fs')
const timing = require('./timing.cjs')
const { local } = require('./lx.cjs')

function stats(errors) {
    errors.sort((a, b) => a - b)
    const n = errors.length
    const mean = errors.reduce((sum, x) => sum + x, 0) / n
    const median = (errors[Math.floor(n / 2)] + errors[Math.floor((n - 1) / 2)]) / 2
    return { mean, median, p90: errors[Math.ceil(n * .9) - 1] }
}

function evaluate(tracks, model) {
    const base = [], refined = []
    let songs = 0, rows = 0, wins = 0
    for (const { split, lines, roman, scored } of tracks) {
        if (split !== 'test') continue
        const plain = timing.prepare(lines, roman, 0)
        const predicted = timing.prepare(lines, roman, 0, model)
        const count = base.length
        let gain = 0
        for (const { i, truth } of scored) {
            // Keep the same common boundaries as the original desktop comparison.
            const boundaries = new Set()
            let offset = 0
            for (const text of timing.splitText(lines[i].words)) {
                if (text.trim()) boundaries.add(offset)
                offset += text.length
            }
            const targets = new Map(truth.map(mark => [mark.offset, mark.ms]))
            const before = base.length
            offset = 0
            for (const [j, unit] of plain[i].units.entries()) {
                const other = predicted[i].units[j]
                if (unit.text !== other.text) throw Error('Model changed display boundaries')
                if (boundaries.has(offset) && targets.has(offset)) {
                    const target = targets.get(offset)
                    const a = Math.abs(unit.start * 1000 - target)
                    const b = Math.abs(other.start * 1000 - target)
                    base.push(a)
                    refined.push(b)
                    gain += a - b
                }
                offset += unit.text.length
            }
            if (base.length > before) rows++
        }
        if (base.length > count) songs++
        if (gain > 0) wins++
    }
    if (!base.length) throw Error('No held-out onsets to compare')
    return { songs, rows, onsets: base.length, wins, baseline: stats(base), model: stats(refined) }
}

function main([database, file, ...other]) {
    if (!database || !file || other.length)
        throw Error('Usage: node tools/lyrics/evaluate.cjs <lx.data.db> <model.json>')
    const model = timing.parseModel(fs.readFileSync(file, 'utf8'))
    if (!model) throw Error('Invalid model')
    const report = evaluate(local(database), model)
    console.log(JSON.stringify(report, (_, x) => typeof x === 'number' ? +x.toFixed(3) : x, 2))
}

if (require.main === module) main(process.argv.slice(2))
module.exports = { evaluate }
