const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function load(name) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const source = fs.readFileSync(file, 'utf8').replace(/^\.pragma library\r?\n/, '')
    const context = vm.createContext({})
    vm.runInContext(source, context, { filename: file })
    return context
}

const match = load('LyricsMatch.js')
const ttml = load('LyricsTtml.js')
const credits = 'livetune / かぐや(cv.夏吉ゆうこ) / 超かぐや姫！'
const album = '超かぐや姫！'
const reply = match.netease({
    id: 3340114785, name: 'Reply', dt: 269343,
    ar: [{ name: 'livetune', alias: ['kz'] }, { name: 'かぐや(cv.夏吉ゆうこ)' }, { name: album }],
    al: { name: album }
})

function target(artist) {
    return { title: 'Reply', artists: match.credits(artist), album, duration: 269.343 }
}

test('Reply matches split Windows credits and rejects other recordings', () => {
    const candidates = [
        { ...reply, id: '1', artists: ['Other'] },
        { ...reply, id: '2', title: 'Reply (Live)' },
        { ...reply, id: '3', duration: 275.5 },
        reply
    ]
    for (const artist of [credits, credits.replaceAll(' / ', ', '), 'livetune / 夏吉ゆうこ', 'kz']) {
        const songs = match.rank(target(artist), candidates)
        assert.deepEqual(Array.from(songs, song => song.id), ['3340114785'], artist)
    }
})

test('search terms drop duplicate album names and narrow to the lead artist', () => {
    const song = target(credits)
    const full = 'Reply ' + credits
    assert.deepEqual(Array.from(match.searchTerms(song, credits)), [full, 'Reply livetune'])
    song.album = 'Soundtrack'
    assert.deepEqual(Array.from(match.searchTerms(song, credits)), [full + ' Soundtrack', full, 'Reply livetune'])
    assert.equal(match.songTitle('livetune - Reply', credits), 'Reply')
    assert.equal(match.songTitle('Reply / Live', credits), 'Reply / Live')
})

test('aliases require a close duration and ambiguous title-only matches are skipped', () => {
    const alias = target('kz')
    assert.equal(match.rank({ ...alias, duration: 0 }, [reply]).length, 0)
    assert.equal(match.rank({ ...alias, duration: 273 }, [reply]).length, 0)
    const noArtist = { ...target(''), album: '' }
    assert.equal(match.rank(noArtist, [reply, { ...reply, id: '4' }]).length, 0)
    assert.equal(match.rank({ ...noArtist, duration: 0 }, [reply]).length, 0)
})

test('TTML keeps lead vocals and converts absolute spans to offsets in seconds', () => {
    const lines = ttml.parseTtml('<tt><p begin="01:02.000">'
        + '<span begin="62.125s" end="63s">a&amp;b</span> '
        + '<span begin="63000ms" end="64s">c</span>'
        + '<span ttm:role="x-translation">ignore</span></p></tt>')
    assert.equal(lines.length, 1)
    assert.equal(lines[0].words, 'a&b c')
    assert.deepEqual(Array.from(lines[0].timedUnits, unit => ({ ...unit })), [
        { text: 'a&b ', start: 0.125, end: 1 },
        { text: 'c', start: 1, end: 2 }
    ])
})

test('malformed or truncated TTML cannot replace usable timed lines', () => {
    const existing = [{ at: 200, words: 'sample' }]
    assert.equal(ttml.parseTtml('<p begin="1s"><span>incomplete').length, 0)
    assert.equal(ttml.fits([{ at: 2, end: 5 }], 269, false, existing), false)
    assert.equal(ttml.fits([{ at: 2, end: 130 }], 269, true, existing), false)
    assert.equal(ttml.fits([{ at: 2, end: 210 }], 269, true, existing), true)
})

const timing = load('LyricsTiming.js')
const desktop = load('../FrameDesktop/components/CloudLyricsLayout.js')

test('a full-line block uses the same estimates as a plain cue and keeps its end as a limit', () => {
    const words = 'A B C D'
    const unit = { text: words, start: 0, end: 1 }
    const [plain] = timing.prepare([{ at: 1, words, span: 1 }], [], 8)
    for (const key of ['timedUnits', 'characterUnits']) {
        const row = { at: 1, words, span: 3, [key]: [unit] }
        const before = structuredClone(row)
        const [line] = timing.prepare([row], [], 8)
        assert.equal(line.estimated, true)
        assert.deepEqual(line.units, plain.units)
        assert.equal(line.units.length, 4)
        assert.ok(line.units[1].start < .25)
        assert.equal(line.units.at(-1).end, 1)
        assert.equal(timing.prepare([{ ...row, span: .5 }], [], 8)[0].units.at(-1).end, .5)
        assert.equal(timing.prepare([row], [], 1.75)[0].units.at(-1).end, .75)
        assert.deepEqual(row, before)
    }
})

test('a provisional tail is ignored only for a complete cue without internal timing', () => {
    const words = 'A B C D'
    const unit = { text: words, start: 0, end: .35 }
    const row = { at: 1, words, span: 2, characterUnits: [unit] }
    const show = extra => timing.prepare([{ ...row, ...extra }], [], 5)[0]
    assert.equal(show({}).units.at(-1).end, .35)
    assert.ok(show({ openEnd: true }).units.at(-1).end > .35)
    assert.equal(show({ openEnd: true, span: .2 }).units.at(-1).end, .2)
    for (const text of ['one', 'きょ', '👩‍💻', '甲']) {
        assert.equal(show({ words: text, characterUnits: [{ ...unit, text }] }).estimated, false)
    }
    for (const change of [{ start: .01 }, { text: 'A B' }, { end: 0 }]) {
        assert.equal(show({ characterUnits: [{ ...unit, ...change }] }).estimated, false)
    }
    const pair = [{ ...unit, text: 'A B ' }, { text: 'C D', start: .42, end: 1 }]
    const supplied = show({ characterUnits: pair })
    assert.equal(supplied.estimated, false)
    assert.equal(supplied.units[2].start, .42)
})

test('TTML distinguishes a full span from a partial one before merging untimed text', () => {
    const show = text => {
        const rows = ttml.parseTtml('<p begin="1" end="1.5">' + text + '</p>')
        const before = JSON.stringify(rows)
        const [line] = timing.prepare(rows, [], 7)
        assert.equal(JSON.stringify(rows), before)
        return line
    }
    const span = '<span begin="1" end="2">A <span>B</span> C</span>'
    const full = show(' ' + span + ' <span ttm:role="x-translation">ignore</span>')
    assert.equal(full.estimated, true)
    assert.equal(full.units.at(-1).end, .5)
    for (const text of ['D ' + span, span + ' D', span + '<span> D</span>']) {
        const line = show(text)
        assert.equal(line.estimated, false)
        assert.equal(line.units.at(-1).end, 1)
    }
})

test('mixed tracks preserve provider timing, including late upgrades, without writing estimates back', () => {
    const timedUnits = [{ text: 'xy', start: .2, end: .7 }]
    const characterUnits = [{ text: 'ab', start: .1, end: .2 }]
    const lines = [
        { at: 1, words: 'xy', timedUnits, span: 2 },
        { at: 3, words: 'ab', timedUnits: [], characterUnits, span: 2 },
        { at: 5, words: 'one two' }
    ]
    const before = structuredClone(lines)
    const result = timing.prepare(lines, [], 8)
    assert.deepEqual(Array.from(result[0].units, u => ({ ...u })), timedUnits)
    assert.deepEqual(Array.from(result[1].units, u => ({ ...u })), characterUnits)
    assert.equal(result[2].estimated, true)
    assert.deepEqual(lines, before)
    lines[2].timedUnits = [{ text: 'one two', start: .04, end: 2.5 }]
    const updated = timing.prepare(lines, [], 8)
    assert.equal(updated[2].estimated, false)
    assert.equal(updated[2].units[0].start, .04)
    assert.equal(updated[2].units.at(-1).end, 2.5)
    assert.equal(lines[2].timedUnits.length, 1)
})

test('preserves kana clusters, joined emoji and text when allocating pause time', () => {
    const words = 'きょっ、ぱ 👩‍💻 check-in!'
    const [line] = timing.prepare([{ at: 1, words, span: .8 }], [], 2)
    assert.deepEqual(Array.from(line.units, u => u.text), ['きょ', 'っ、', 'ぱ ', '👩‍💻 ', 'check-in!'])
    assert.equal(line.units.map(u => u.text).join(''), words)
    assert.ok(line.units[1].end - line.units[1].start > line.units[0].end)
    let end = 0
    for (const unit of line.units) {
        assert.equal(unit.start, end)
        assert.ok(unit.end > unit.start && unit.end <= .8)
        end = unit.end
    }
})

test('only a nearby reading consistent with the kana can change a kanji duration', () => {
    const lines = [{ at: 2, words: '青いあ', span: 1 }]
    const onset = readings => timing.prepare(lines, readings, 4)[0].units[1].start
    const base = onset([])
    assert.ok(onset([{ at: 2.04, words: 'aoi a' }]) > base)
    assert.equal(onset([{ at: 2.2, words: 'aoi a' }]), base)
    assert.equal(onset([{ at: 2, words: 'ao u u' }]), base)
    const pair = [{ ...lines[0], span: .1 }, { at: 2.1, words: '青いあ', span: 1 }]
    const result = timing.prepare(pair, [{ at: 2.09, words: 'aoi a' }], 4)
    assert.equal(result[0].units[1].start, timing.prepare(pair, [], 4)[0].units[1].start)
    assert.ok(result[1].units[1].start > base)
})

test('local pace limits instrumental gaps and respects the remaining track time', () => {
    const words = '甲乙丙丁'
    const gap = span => timing.prepare([
        { at: 0, words, span }, { at: span, words, span: 30 }, { at: span + 30, words }
    ], [], span + 30.5)
    const fast = gap(1.2)
    const slow = gap(3)
    assert.ok(slow[1].units[1].start > fast[1].units[1].start)
    assert.ok(slow[1].units.at(-1).end < 5)
    assert.ok(fast[2].units.at(-1).end <= .5)
})

test('desktop consumes the same estimated units and fades at an explicit blank cue', () => {
    const lines = timing.prepare([
        { at: 1, words: 'きゅう ABC', span: 1 },
        { at: 2, words: '', span: 10 },
        { at: 12, words: '例' }
    ], [], 15)
    assert.equal(lines[1].units.length, 0)
    assert.equal(lines[1].estimated, false)
    const score = desktop.layout(lines, 15)
    assert.equal(score.length, 2)
    assert.equal(score[0].fadeStart, 2)
    const tokens = score[0].rows.flat()
    assert.equal(tokens.length, lines[0].units.length)
    lines[0].units.forEach((unit, i) => {
        assert.equal(tokens[i].text, unit.text)
        assert.equal(tokens[i].start, 1 + unit.start)
        assert.ok(Math.abs(tokens[i].end - 1 - unit.end) < 1e-9)
    })
})

test('subdivide a timed phrase once for both views without changing the source', () => {
    const timedUnits = [{ text: ' 甲乙丙', start: .25, end: 3.25 }, { text: ' 👩‍💻', start: 4, end: 5 }]
    const [line] = timing.prepare([{ at: 1, words: '甲乙丙 👩‍💻', timedUnits }], [], 10)
    assert.equal(line.estimated, false)
    assert.equal(timedUnits[0].text, ' 甲乙丙')
    assert.deepEqual(Array.from(line.units, unit => unit.start), [.25, 1.25, 2.25, 4])
    assert.deepEqual(Array.from(line.units, unit => unit.text), ['甲', '乙', '丙 ', '👩‍💻'])
    const tokens = desktop.layout([line], 10)[0].rows.flat()
    assert.deepEqual(Array.from(tokens, token => token.start), [1.25, 2.25, 3.25, 5])
})

test('respect the end of a line-only TTML cue and keep accented words intact', () => {
    const raw = ttml.parseTtml('<p begin="1s" end="1.6s">Привет café</p>')
    const [line] = timing.prepare(raw, [], 10)
    assert.deepEqual(Array.from(line.units, u => u.text), ['Привет ', 'café'])
    assert.ok(line.units.at(-1).end <= .601)
})

function testModel(bias) {
    const rows = Array.from({ length: 12 }, () => Array(33).fill(0))
    return timing.parseModel(JSON.stringify([bias, ...rows]))
}

test('refine a full-line cue without passing the cue, next line or track end', () => {
    const words = 'A B C D'
    const row = { at: 1, words, span: 2, timedUnits: [{ text: words, start: 0, end: 1 }] }
    const model = testModel(32)
    for (const [extra, duration, limit] of [[{}, 5, 1], [{ span: .75 }, 5, .75],
            [{ cueDuration: .6 }, 5, .6], [{}, 1.5, .5]]) {
        const cue = { ...row, ...extra }
        const before = structuredClone(cue)
        const [original] = timing.prepare([cue], [], duration)
        const [line] = timing.prepare([cue], [], duration, model)
        const [plain] = timing.prepare([{ at: 1, words, span: limit }], [], duration, model)
        assert.deepEqual(line, plain)
        assert.ok(line.estimated)
        assert.ok(line.units[1].start > original.units[1].start)
        assert.equal(line.units.at(-1).end, limit)
        for (const unit of line.units)
            assert.ok(unit.end > unit.start)
        assert.deepEqual(cue, before)
    }
    const pair = { ...row, timedUnits: [
        { text: 'A B ', start: 0, end: .42 }, { text: 'C D', start: .42, end: 1 }
    ] }
    const supplied = timing.prepare([pair], [], 5)
    assert.equal(supplied[0].estimated, false)
    assert.deepEqual(timing.prepare([pair], [], 5, model), supplied)
})

test('a missing or invalid model falls back to the original timeline', () => {
    const lines = [{ at: 0, words: '甲乙丙丁', span: 2 }]
    const original = timing.prepare(lines, [], 2)
    const valid = JSON.stringify(testModel(0))
    for (const raw of [undefined, '', '{', '{}', '[1]', valid.slice(0, -2) + ']',
        valid.replace('[0,0,', '[0,'), valid.replace('[0,', '[null,'),
        valid.replace('[0,', '[1e999,'), valid.replace('[0,', '[33,'), valid + ' '.repeat(16384)]) {
        const model = timing.parseModel(raw)
        assert.equal(model, null)
        assert.deepEqual(timing.prepare(lines, [], 2, model), original)
    }
})

test('rescale onsets at known boundaries until real word timestamps arrive', () => {
    const model = testModel(Math.log(.75))
    const line = { at: 1, words: '甲乙丙丁', span: 2 }
    const [base] = timing.prepare([line], [], 3)
    const [refined] = timing.prepare([line], [], 3, model)
    assert.ok(refined.estimated)
    assert.equal(refined.units.length, 4)
    refined.units.forEach((u, i) => assert.ok(Math.abs(u.start - .75 * base.units[i].start) < 1e-9))
    const tokens = desktop.layout([refined], 3)[0].rows.flat()
    assert.deepEqual(Array.from(tokens, t => t.start), Array.from(refined.units, u => 1 + u.start))
    for (const key of ['timedUnits', 'characterUnits']) {
        const supplied = { ...line, [key]: [{ text: line.words, start: .2, end: 1.75 }] }
        const before = structuredClone(supplied)
        assert.deepEqual(timing.prepare([line, supplied], [], 3, model)[1], timing.prepare([supplied], [], 3)[0])
        assert.deepEqual(supplied, before)
    }
})

test('bound repeated lines and instrumental gaps even with extreme model outputs', () => {
    const words = '甲乙丙丁'
    const lines = [{ at: 0, words, span: 1.2 }, { at: 1.2, words, span: 30 },
        { at: 31.2, words, span: 2, end: 31.8 }, { at: 33.2, words, span: 3 }]
    for (const bias of [-32, 32]) {
        const rows = timing.prepare(lines, [], 33.7, testModel(bias))
        for (const [i, row] of rows.entries()) {
            let end = 0
            for (const u of row.units) {
                assert.equal(u.start, end)
                assert.ok(u.end > u.start && u.end <= [1.2, 5, .601, .5][i])
                end = u.end
            }
        }
    }
})

test('skip unknown, very short or unusually long inputs', () => {
    const words = 'あいうえお'
    for (const line of [{ words }, { words, span: Infinity }, { words, span: .3 },
        { words: '甲乙丙', span: 2 }, { words: words.repeat(20), span: 10 }]) {
        const lines = [{ at: 0, ...line }]
        assert.deepEqual(timing.prepare(lines, [], 0, testModel(.5)), timing.prepare(lines, [], 0))
    }
})

test('GTSinger pauses consume time without creating display units or extra targets', () => {
    const { take } = require('../tools/lyrics/gtsinger.cjs')
    const track = take([
        { txt: ['<AP>', '甲', '<SP>', '乙'], word_durs: [.25, .25, .5, .25] },
        { txt: ['<SP>'], word_durs: [.5] },
        { txt: ['<AP>', 'きょ', 'う'], word_durs: [.25, .25, .25] }
    ])
    assert.deepEqual(track.lines, [{ at: .25, words: '甲乙', span: 1.75 }, { at: 2, words: 'きょう', span: 0 }])
    assert.deepEqual(track.scored, [{ i: 0, truth: [{ offset: 1, ms: 750 }] },
        { i: 1, truth: [{ offset: 2, ms: 250 }] }])
    assert.throws(() => take([{ txt: ['a'], word_durs: [] }]), /annotations/)
})
