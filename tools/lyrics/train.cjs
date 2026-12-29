'use strict'

// Offline, dependency-free trainer. Keep samples in memory and export weights only.
const fs = require('node:fs')
const timing = require('./timing.cjs')
const { local } = require('./lx.cjs')

const FEATURES = 31
const HIDDEN = 12
const WIDTH = FEATURES + 2
const EPOCHS = 22
const BATCH = 512
const GTSINGER_WEIGHT = 0.125

function samples(tracks) {
    let capacity = 0
    for (const track of tracks)
        for (const { truth } of track.scored) capacity += truth.length
    // Each sample holds features, the heuristic onset and the measured onset (seconds).
    const data = new Float32Array(capacity * WIDTH)
    let cursor = 0
    for (const { lines, roman, scored } of tracks) {
        const rows = lines.map(({ at, span, words }) => ({ at, gap: span, words }))
        timing.weighLines(rows, roman)
        const song = timing.songRhythm(rows)
        for (const { i, truth } of scored) {
            const row = rows[i]
            if (row.parts.length < 4 || row.parts.length > 96 || !Number.isFinite(row.gap) || row.gap < .35)
                continue
            const pace = timing.localPace(rows, i)
            const units = timing.estimate(row, pace, Infinity)
            const targets = new Map(truth.map(mark => [mark.offset, mark.ms / 1000]))
            let offset = 0
            timing.onsetFeatures(rows, i, pace, song, (j, features) => {
                offset += units[j - 1].text.length
                if (!targets.has(offset)) return
                if (features.length !== FEATURES) throw Error('Unexpected feature count')
                data.set(features, cursor)
                cursor += FEATURES
                data[cursor++] = units[j].start
                data[cursor++] = targets.get(offset)
            })
        }
    }
    const result = data.subarray(0, cursor)
    if (!result.every(Number.isFinite)) throw Error('Non-finite training data')
    return result
}

function train(lx, extra, validation) {
    const localCount = lx.length / WIDTH
    const count = localCount + extra.length / WIDTH
    const validationCount = validation.length / WIDTH
    if (!localCount || !validationCount) throw Error('Need usable LX tracks in both training and validation')
    console.log('Training onsets', localCount, 'LX +', count - localCount, 'GTSinger, validation', validationCount)

    let seed = 111
    function random() {
        seed = (Math.imul(1664525, seed) + 1013904223) >>> 0
        return seed / 4294967296
    }

    // Output bias, then [output weight, hidden bias, ...input weights] per neuron.
    const weights = new Float64Array(1 + HIDDEN * WIDTH)
    const gradient = new Float64Array(weights.length)
    const first = new Float64Array(weights.length)
    const second = new Float64Array(weights.length)
    const hidden = new Float64Array(HIDDEN)
    for (let j = 1; j < weights.length; j += WIDTH) {
        weights[j] = (random() - .5) * .1
        for (let k = j + 1; k < j + WIDTH; k++) weights[k] = (random() - .5) * .45
    }

    function visit(data, i, weight) {
        let correction = weights[0]
        for (let a = 0, j = 1; a < HIDDEN; a++, j += WIDTH) {
            let value = weights[j + 1]
            for (let k = 0; k < FEATURES; k++) value += weights[j + k + 2] * data[i + k]
            hidden[a] = Math.tanh(value)
            correction += weights[j] * hidden[a]
        }
        const onset = data[i + FEATURES] * Math.exp(Math.max(-1, Math.min(1, correction)))
        const error = onset - data[i + FEATURES + 1]
        if (!weight) return Math.abs(error)

        // Smooth absolute error at 40 ms and cap the scale of late-onset gradients.
        const dy = weight * Math.min(onset, 4) * error / Math.sqrt(error * error + .0016)
        gradient[0] += dy
        for (let a = 0, j = 1; a < HIDDEN; a++, j += WIDTH) {
            gradient[j] += dy * hidden[a]
            const delta = dy * weights[j] * (1 - hidden[a] * hidden[a])
            gradient[j + 1] += delta
            for (let k = 0; k < FEATURES; k++) gradient[j + k + 2] += delta * data[i + k]
        }
    }

    let step = 0
    function adam(rate) {
        step++
        const scale = rate * Math.sqrt(1 - .999 ** step) / (1 - .9 ** step)
        for (let j = 0; j < weights.length; j++) {
            const g = gradient[j] / BATCH
            first[j] = .9 * first[j] + .1 * g
            second[j] = .999 * second[j] + .001 * g * g
            weights[j] -= scale * first[j] / (Math.sqrt(second[j]) + 1e-8)
            gradient[j] = 0
        }
    }

    const order = Array.from({ length: count }, (_, i) => i)
    let best = Infinity, selected
    for (let epoch = 1; epoch <= EPOCHS; epoch++) {
        for (let i = count - 1; i > 0; i--) {
            const j = Math.floor(random() * (i + 1))
            const previous = order[i]
            order[i] = order[j]
            order[j] = previous
        }
        const rate = .003 * (.1 + .9 * (1 + Math.cos(Math.PI * epoch / EPOCHS)) * .5)
        for (let k = 0; k < count; k++) {
            const i = order[k]
            if (i < localCount) visit(lx, i * WIDTH, 1)
            else visit(extra, (i - localCount) * WIDTH, GTSINGER_WEIGHT)
            if ((k + 1) % BATCH === 0 || k + 1 === count) adam(rate)
        }
        let error = 0
        for (let i = 0; i < validation.length; i += WIDTH) error += visit(validation, i, 0)
        error *= 1000 / validationCount
        if (error < best) {
            best = error
            selected = weights.slice()
        }
    }
    if (!selected?.every(Number.isFinite)) throw Error('No valid model')
    console.log('Best validation MAE on trainable onsets (ms)', best.toFixed(2))
    const model = [selected[0]]
    for (let j = 1; j < selected.length; j += WIDTH) model.push(Array.from(selected.subarray(j, j + WIDTH)))
    return JSON.stringify(model, (_, value) => typeof value === 'number' ? +value.toFixed(5) : value)
}

function main([database, output, root, ...other]) {
    if (!database || !output || other.length)
        throw Error('Usage: node tools/lyrics/train.cjs <lx.data.db> <output.json> [gtsinger-root]')
    if (fs.existsSync(output)) throw Error('Choose a new output path')
    const tracks = local(database)
    const validation = samples(tracks.filter(track => track.split === 'validation'))
    const lx = samples(tracks.filter(track => track.split === 'train'))
    const extra = root ? samples(require('./gtsinger.cjs').external(root, tracks)) : new Float32Array()
    if (root && !extra.length) throw Error('No usable GTSinger onsets')
    const raw = train(lx, extra, validation)
    if (!timing.parseModel(raw)) throw Error('Invalid model')
    fs.writeFileSync(output, raw, { flag: 'wx', mode: 0o600 })
}

if (require.main === module) main(process.argv.slice(2))
