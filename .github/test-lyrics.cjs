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
