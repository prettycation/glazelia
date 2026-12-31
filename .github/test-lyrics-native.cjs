const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function library(name, imports = {}) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const context = vm.createContext(imports)
    const code = fs.readFileSync(file, 'utf8').replace(/^\.(pragma|import) .+$/gm, '')
    vm.runInContext(code, context, { filename: file })
    return context
}

const Ttml = library('LyricsTtml.js')
const Timing = library('LyricsTiming.js')
const Selection = library('LyricsSelection.js', { Timing })
const Qt = { atob: value => Buffer.from(value, 'base64').toString('utf8') }
const { parseQrc, parseKrc } = library('LyricsNative.js', { Qt, Ttml })

test('bundled libraries, notices and lyrics integration fit in 100 KiB on Windows', t => {
    const shared = path.join(__dirname, '../widgets/Shared')
    function bytes(file) {
        const text = fs.readFileSync(path.join(shared, file), 'utf8')
        return Buffer.byteLength(text.replace(/\r?\n/g, '\r\n'))
    }
    // Count the entire vendor directory and provider modules, including QQ.
    const files = fs.readdirSync(shared).filter(name => /^Lyrics.*\.(?:m?js|qml)$/.test(name)
        && !['LyricsStore.qml', 'LyricsMatch.js', 'LyricsTiming.js', 'LyricsTtml.js'].includes(name))
    for (const entry of fs.readdirSync(path.join(shared, 'vendor'), { recursive: true, withFileTypes: true }))
        if (entry.isFile())
            files.push(path.relative(shared, path.join(entry.parentPath, entry.name)))
    let total = files.reduce((sum, file) => sum + bytes(file), 0)
    // Shallow CI checkouts lack the base commit. Exclude only the unchanged
    // CRLF bytes from 15bb3ae (file size minus all added lines in git diff -U0).
    for (const [file, inherited] of Object.entries({
        'LyricsStore.qml': 18597,
        'LyricsMatch.js': 3717,
        '../FrameDesktop/scripts/read_lx_lyrics.py': 3339,
        '../../THIRD_PARTY_NOTICES.md': 6320
    }))
        total += Math.max(0, bytes(file) - inherited)
    t.diagnostic(`${total} / 102400 bytes including CRLF`)
    assert.ok(total <= 100 * 1024, `Lyrics integration uses ${total} bytes`)
})

test('broken payloads and oversized decompression never produce a partial lyric', () => {
    const { deflateSync } = require('node:zlib')
    const { inflateText } = require('../widgets/Shared/LyricsInflate.mjs')
    const codec = require('../widgets/Shared/LyricsCodec.mjs')
    assert.equal(codec.qrc('00'.repeat(8)), '')
    for (const value of [null, {}, '', '?', 'a3JjMQ==', 'a3JjMg==', 'A'.repeat(2 ** 21 + 4)]) {
        assert.equal(codec.qrc(value), '')
        assert.equal(codec.krc(value), '')
    }
    const compressed = deflateSync('甲乙'.repeat(40000))
    assert.equal(inflateText(compressed), '甲乙'.repeat(40000))
    assert.throws(() => inflateText(compressed.subarray(0, -3)))
    assert.throws(() => inflateText(deflateSync('A'.repeat(2 ** 20 + 1))), RangeError)
})

test('QRC XML decodes entities once and offsets the line without moving its word boundaries', () => {
    const track = parseQrc('<?xml version="1.0"?><QrcInfos><Lyric_1 LyricType="1" '
        + 'LyricContent="[offset:+200]&#13;&#10;[1250,900]A &amp; (1300,450)B(1750,400)&#xA;'
        + '[3000,900]&amp;lt;(3000,900)"/></QrcInfos>')
    assert.equal(track.lines.length, 2)
    assert.deepEqual(structuredClone(track.lines[0]), {
        at: 1.45, end: 2.35, words: 'A & B', characterUnits: [],
        timedUnits: [{ text: 'A & ', start: .05, end: .5 }, { text: 'B', start: .5, end: .9 }]
    })
    assert.equal(track.lines[1].words, '&lt;')
    assert.equal(parseQrc("<Lyric_1 LyricContent='[1000,500]A(1000,500)'/>").lines[0].words, 'A')
})

test('plain QRC and KRC preserve spaces and share the same relative playback timeline', () => {
    const qrc = parseQrc('[offset:-125]\r\n[2000,800]one(2000,300) (2300,0)two(2400,600)')
    const krc = parseKrc('[offset:-125]\n[2000,800]<0,300,0>one<300,0,0> <400,600,1>two')
    assert.deepEqual(structuredClone(qrc), structuredClone(krc))
    const [line] = krc.lines
    assert.equal(line.at, 1.875)
    assert.equal(line.end, 2.675)
    assert.equal(line.words, 'one two')
    assert.equal(Selection.boundaries(line), 1)
    const [display] = Timing.prepare(krc.lines, [], 10)
    assert.equal(display.estimated, false)
    assert.deepEqual(structuredClone(display.units), [
        { text: 'one ', start: 0, end: .3 }, { text: 'two', start: .4, end: .8 }
    ])
})

test('KRC auxiliary tracks follow original timestamps including optional blank cues', () => {
    const language = Buffer.from(JSON.stringify({ content: [
        { type: 0, lyricContent: [['jia ', 'yi'], ['bing']] },
        { type: 1, lyricContent: [['译一'], [''], ['译二']] }
    ] })).toString('base64')
    const track = parseKrc('[language:' + language + ']\n[offset:250]\n'
        + '[1000,800]<0,400,0>甲<400,400,0>乙\n[2000,700]\n[3000,400]<0,400,0>丙')
    assert.deepEqual(Array.from(track.translation, line => [line.at, line.words]), [[1.25, '译一'], [3.25, '译二']])
    assert.deepEqual(Array.from(track.romanization, line => [line.end, line.words]), [[2.05, 'jia yi'], [3.65, 'bing']])
    assert.equal(track.romanization[0].timedUnits.length, 0)
})

test('unreadable or misaligned language metadata leaves the KRC vocal intact', () => {
    const broken = Buffer.from(JSON.stringify({ content: [
        null, { type: 1, lyricContent: [['wrong'], ['size']] }, { type: 0, lyricContent: [[42]] }
    ] })).toString('base64')
    for (const language of ['?', 'bm90LWpzb24=', broken]) {
        const track = parseKrc('[language:' + language + ']\n[1000,400]<0,200,0>甲<200,200,0>乙')
        assert.equal(track.translation.length, 0)
        assert.equal(track.romanization.length, 0)
        assert.equal(Selection.boundaries(track.lines[0]), 1)
    }
})

test('incomplete, out-of-order or invalid times keep the entire row as a fallback', () => {
    const inputs = [
        parseQrc('[1000,800]甲(900,300)乙(1400,200)'),
        parseQrc('[1000,800]甲(1100,300)乙'),
        parseKrc('[1000,800]甲<200,400,0>乙'),
        parseKrc('[1000,800]<-25,250,0>甲<300,450,0>乙'),
        parseKrc('[1000,800]<0,250,0>甲<300,-50,0>乙'),
        parseKrc('[1000,800]<0,250,0>甲<0,450,0>乙'),
        parseKrc('[1000,800]<200,250,0>甲<100,450,0>乙'),
        parseKrc('[1000,800]<0,250,0>甲<800,450,0>乙'),
        parseKrc('[1000,800]<0,250,0>甲<300,0,0>乙'),
        parseKrc('[1000,800]甲乙')
    ]
    for (const track of inputs) {
        assert.equal(track.lines[0].words, '甲乙')
        assert.equal(track.lines[0].timedUnits.length, 0)
        assert.equal(Timing.prepare(track.lines, [], 10)[0].estimated, true)
    }
    const [single] = parseQrc('[1000,600]甲乙(1000,600)').lines
    assert.equal(Selection.boundaries(single), 0)
    assert.equal(Timing.prepare([single], [], 10)[0].estimated, true)
})

test('bad input cannot introduce impossible line times or fall through to unrelated XML', () => {
    for (const parser of [parseQrc, parseKrc]) {
        for (const bad of [null, {}, '[100,0]甲', '[999999999999999999,400]甲', '[00:01]甲',
            '[offset:-9007199254740992]\n[1000,500]甲',
            '[100,400]甲' + ' '.repeat(1024 * 1024)])
            assert.deepEqual(structuredClone(parser(bad)), { lines: [], translation: [], romanization: [] })
    }
    assert.equal(parseQrc('<other>\n[100,400]甲\n</other>').lines.length, 0)
})
