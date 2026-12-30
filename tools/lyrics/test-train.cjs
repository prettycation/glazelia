'use strict'

const assert = require('node:assert/strict')
const { spawnSync } = require('node:child_process')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { DatabaseSync } = require('node:sqlite')
const test = require('node:test')
const timing = require('./timing.cjs')
const { evaluate } = require('./evaluate.cjs')
const { local } = require('./lx.cjs')

function fixture(file) {
    const db = new DatabaseSync(file)
    try {
        db.exec('CREATE TABLE lyric(id, source, type, text); CREATE TABLE my_list_music_info(id, name)')
        const insert = db.prepare("INSERT INTO lyric VALUES (?, 'raw', 'lxlyric', ?)")
        for (let i = 0; i < 40; i++) {
            const ch = String.fromCharCode(0x4e00 + i)
            const line = [0, 140, 390, 600].map(ms => `<${ms},100>${ch}`).join('')
            const text = Array.from({ length: 6 }, (_, j) => `[00:0${j}.00]${line}`).join('\n')
            insert.run(i, i % 2 ? Buffer.from(text).toString('base64') : text)
        }
        db.exec("INSERT INTO my_list_music_info VALUES (0, 'Example'), (4, 'Example (live)')")
    } finally {
        db.close()
    }
}

test('read-only LX training excludes holdout variants and exports a usable model once', t => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'glazelia-lyrics-'))
    const file = path.join(dir, 'lx.data.db')
    const output = path.join(dir, 'model.json')
    t.after(() => {
        fs.rmSync(output, { force: true })
        if (fs.existsSync(file)) fs.chmodSync(file, 0o600)
        fs.rmSync(file, { force: true })
        fs.rmdirSync(dir)
    })

    assert.throws(() => local(file))
    assert.equal(fs.existsSync(file), false)
    fixture(file)
    fs.chmodSync(file, 0o400)
    const before = fs.readFileSync(file)
    const tracks = local(file)
    assert.equal(tracks.length, 40)
    assert.equal(tracks[0].split, 'excluded')
    assert.equal(tracks[4].split, 'test')
    assert.equal(tracks[0].cluster, tracks[4].cluster)
    assert.equal(tracks.filter(track => track.split === 'test').length, 8)
    const train = new Set(tracks.filter(track => track.split === 'train').map(track => track.cluster))
    assert.ok(train.size && tracks.some(track => track.split === 'validation'))
    for (const track of tracks.filter(track => track.split !== 'train'))
        assert.ok(!train.has(track.cluster))

    const run = () => spawnSync(process.execPath, [path.join(__dirname, 'train.cjs'), file, output], { encoding: 'utf8' })
    const first = run()
    assert.equal(first.status, 0, first.stderr)
    const raw = fs.readFileSync(output, 'utf8')
    const model = timing.parseModel(raw)
    assert.ok(model)
    const report = evaluate(tracks, model)
    assert.equal(report.songs, 8)
    assert.equal(report.onsets, 8 * 6 * 3)
    assert.ok(Number.isFinite(report.model.mean))
    const { lines } = tracks[0]
    const onset = weights => timing.prepare(lines, [], 6, weights)[0].units[1].start
    assert.ok(Number.isFinite(onset(model)))
    assert.notEqual(onset(model), onset(null))

    const second = run()
    assert.notEqual(second.status, 0)
    assert.match(second.stderr, /Choose a new output path/)
    assert.equal(fs.readFileSync(output, 'utf8'), raw)
    assert.deepEqual(fs.readFileSync(file), before)
})
