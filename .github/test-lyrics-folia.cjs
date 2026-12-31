const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function load(name, imports = {}) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const source = fs.readFileSync(file, 'utf8')
        .replace(/^\.pragma library\r?\n/, '')
        .replace(/^\.import "LyricsMatch.js" as Match\r?\n/, '')
    const context = vm.createContext(imports)
    vm.runInContext(source, context, { filename: file })
    return context
}

const Match = load('LyricsMatch.js')
const Folia = load('LyricsFolia.js', { Match })
const row = {
    text: 'One two', startTime: 10, endTime: 12,
    words: [
        { text: 'One', startTime: 10, endTime: 10.5 },
        { text: ' two', startTime: 10.5, endTime: 12 }
    ],
    translation: ' 一二 ', romanization: 'yi er',
    backgroundVocals: [{ text: 'echo', startTime: 11, endTime: 12 }]
}
const snapshot = {
    title: 'Alpha - Count', artist: ' Alpha / Beta ', offset: 250, clipStartMs: 9000,
    wordByWord: true, lines: [row]
}

test('Folia requires identifiable current-song metadata, without inventing album or duration', () => {
    const { song } = Folia.parse(snapshot)
    assert.deepEqual(structuredClone(song), { title: 'Count', artists: ['Alpha', 'Beta'], album: '', duration: 0 })
    const target = { title: 'Count', artists: ['Alpha', 'Beta'], album: 'Numbers', duration: 90 }
    assert.equal(Match.confident(target, song), true)
    assert.equal(Match.confident({ ...target, artists: ['Beta'] }, song), false)
    assert.equal(Match.confident({ ...target, title: 'Count (Live)' }, song), false)
    assert.equal(Folia.parse(null), null)
    for (const fields of [{ title: '' }, { artist: '  ' }, { artist: '/' }, { title: 1 }, { lines: [] },
        { lines: {} }, { offset: '0' }, { offset: NaN }, { clipStartMs: -1 }, { clipStartMs: Infinity }])
        assert.equal(Folia.parse({ ...snapshot, ...fields }), null)
})

test('Folia shifts each track once and keeps absolute word timestamps relative to the line', () => {
    const { lines, translation, romanization } = structuredClone(Folia.parse(snapshot))
    const common = { at: 1.25, end: 3.25, timedUnits: [], characterUnits: [] }
    assert.deepEqual(lines, [{ ...common, words: 'One two', timedUnits: [
        { text: 'One', start: 0, end: 0.5 },
        { text: ' two', start: 0.5, end: 2 }
    ] }])
    assert.deepEqual(translation, [{ ...common, words: '一二' }])
    assert.deepEqual(romanization, [{ ...common, words: 'yi er' }])
    const legacy = Folia.parse({ ...snapshot, offset: -250, clipStartMs: undefined })
    assert.equal(legacy.lines[0].at, 9.75)
})

test('Folia preserves an in-progress line and excludes elapsed lines and instrumental dots', () => {
    const lines = [null, { ...row, startTime: 8, endTime: 9 }, row, { ...row, text: '......' },
        { ...row, text: '  ' }, { ...row, endTime: 10 }, { ...row, startTime: '8' }]
    const result = Folia.parse({ ...snapshot, lines, clipStartMs: 11000 })
    assert.equal(result.lines.length, 1)
    assert.equal(result.lines[0].at, -0.75)
    assert.equal(result.lines[0].timedUnits[1].start, 0.5)
    assert.equal(result.translation.length, 1)
    assert.equal(Folia.parse({ ...snapshot, lines, clipStartMs: 12250 }), null)
})

test('Folia clips full-song rows and word ends to a mid-song preview on all tracks', () => {
    const lines = [row, { ...row, startTime: 11, endTime: 12 }, { ...row, startTime: 50, endTime: 60 }]
    const result = Folia.parse({ ...snapshot, lines }, 2.25)
    for (const track of [result.lines, result.translation, result.romanization]) {
        assert.equal(track.length, 1)
        assert.equal(track[0].at, 1.25)
        assert.equal(track[0].end, 2.25)
    }
    assert.equal(result.lines[0].words, 'One two')
    assert.equal(result.lines[0].timedUnits[1].end, 1)
    const prefix = Folia.parse(snapshot, 1.75).lines[0]
    assert.equal(prefix.words, 'One')
    assert.equal(prefix.timedUnits.length, 1)
    assert.equal(prefix.timedUnits[0].end, 0.5)
    assert.equal(Folia.parse(snapshot, 1.25), null)
    const delayed = { ...row, startTime: 9 }
    assert.equal(Folia.parse({ ...snapshot, lines: [delayed] }, 1.25), null)
    const plain = Folia.parse({ ...snapshot, wordByWord: false }, 1.75).lines[0]
    assert.equal(plain.words, 'One two')
    assert.equal(plain.end, 1.75)
})

test('Folia leaves duration checks to the store without an explicit preview window', () => {
    for (const duration of [undefined, 0, -1, NaN, Infinity])
        assert.equal(Folia.parse(snapshot, duration).lines[0].end, 3.25)
    for (const clipStartMs of [undefined, 0])
        assert.equal(Folia.parse({ ...snapshot, clipStartMs }, 1).lines[0].end, 12.25)
})

test('Folia ignores synthetic and malformed word timings without losing line text', () => {
    for (const wordByWord of [false, undefined, 'true'])
        assert.equal(Folia.parse({ ...snapshot, wordByWord }).lines[0].timedUnits.length, 0)
    const [first, second] = row.words
    for (const words of [null, [null], [first], [first, { ...second, startTime: 10 }],
        [first, { ...second, endTime: NaN }], [first, { ...second, text: 'three' }]]) {
        const result = Folia.parse({ ...snapshot, lines: [{ ...row, words }] })
        assert.equal(result.lines[0].words, row.text)
        assert.equal(result.lines[0].timedUnits.length, 0)
    }
    const words = [first, { text: ' ', startTime: 10.5, endTime: 10.5 }, { ...second, text: 'two' }]
    const result = Folia.parse({ ...snapshot, lines: [{ ...row, words }] })
    assert.equal(result.lines[0].timedUnits[0].text, 'One ')
    assert.equal(result.lines[0].timedUnits.length, 2)
})
