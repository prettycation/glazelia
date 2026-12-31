const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

const source = name => fs.readFileSync(path.join(__dirname, '../widgets/Shared', name), 'utf8')
function library(name, imports = {}) {
    const context = vm.createContext(imports)
    vm.runInContext(source(name).replace(/^\.(pragma|import) .+$/gm, ''), context, { filename: name })
    return context
}
const Match = library('LyricsMatch.js')
const Timing = library('LyricsTiming.js')
const Selection = library('LyricsSelection.js', { Timing })
const Folia = library('LyricsFolia.js', { Match })
const Ttml = library('LyricsTtml.js')
const QQ = library('LyricsQQ.js')

// Exercise the actual lookup functions, including asynchronous request ownership.
// The QML bindings and rendering are covered by the Windows smoke test.
const qml = source('LyricsStore.qml')
const functions = qml.slice(qml.indexOf('    function cancel()'), qml.indexOf('    readonly property Process'))
    .replace(/: (?:bool|real|string|var|int)\b/g, '')
const timeout = qml.slice(qml.indexOf('    readonly property Timer timeout:')).match(/onTriggered: \{([^}]+)\}/)[1]
const target = { title: 'Sample', artists: ['Lyra'], album: '', duration: 100 }
const line = '[00:01.00]甲乙\n[01:20.00]丙丁'
const single = '[00:01.00]<00:01.00>甲乙\n[01:20.00]丙丁'
const words = '[00:01.00]<0,400>甲<400,500>乙\n[01:20.00]<0,250>丙<250,300>丁'
const yrc = '[1000,900](1000,400,0)甲(1400,500,0)乙\n[80000,550](80000,250,0)丙(80250,300,0)丁'
const ncm = (id, dt = 100000) => ({ id, name: target.title, ar: [{ name: 'Lyra' }], dt })
const search = (...songs) => ({ result: { songs } })
const qq = { code: 0, request: { code: 0, data: { body: { item_song: [
    { id: 21, mid: 'm21', title: 'Sample', singer: [{ name: 'Lyra' }], interval: 100 }
] } } } }
const ttml = { status: 200, data: { lyrics: '<tt><body><p begin="1s" end="2s">'
    + '<span begin="1s" end="1.4s">甲</span><span begin="1.4s" end="2s">乙</span></p>'
    + '<p begin="80s"><span begin="80s" end="80.3s">丙</span><span begin="80.3s" end="81s">丁</span></p></body></tt>' } }

function fixture(options = {}) {
    const calls = []
    class Request {
        static DONE = 4
        open(method, url) { Object.assign(this, { method, url }) }
        setRequestHeader() {}
        send(body) { this.body = body; calls.push(this) }
        abort() { this.aborted = true; this.reply(null, 0) }
        reply(data, status = 200) {
            Object.assign(this, { status, readyState: Request.DONE, responseText: JSON.stringify(data) })
            this.onreadystatechange()
        }
    }
    const timer = { restart() {}, stop() {} }
    const s = vm.createContext({
        Match, Timing, Folia, Selection, QQ, Ttml, XMLHttpRequest: Request,
        MediaStore: { playhead: 0 }, FileStore: { exists: () => false },
        localCache: {}, lookup: timer, timeout: { ...timer }, calls,
        target, artist: 'Lyra', duration: 100, leadArtist: 'Lyra', query: 'Sample%20Lyra',
        track: 'Lyra - Sample', trackKey: 'key', cache: new Map(), lyricsDirectory: '.',
        enabled: true, fetchOnline: true, readLxCache: false, playing: true, useFolia: false,
        neteaseApi: '', request: null, lookupPending: true, retryLocalCache: false, ...options
    })
    s.store = s
    Object.defineProperty(s, 'displayLines', { get: () =>
        s.heldLines || Timing.prepare(s.lines, s.romanizationLines, s.duration) })
    vm.runInContext(functions + '\nfunction expire() {' + timeout + '}', s, { filename: 'LyricsStore.qml' })
    s.clearLyrics()
    s.reply = (part, data, status) => {
        assert.ok(s.request, 'expected ' + part + ', got no request')
        assert.ok(s.request.url.includes(part), s.request.url + ' should contain ' + part)
        s.request.reply(data, status)
    }
    return s
}

test('a whole-line stamp is a fallback, even when the next provider times just one line', () => {
    const s = fixture()
    assert.equal(s.wordTimed(s.parseLrc(single)), false)
    assert.equal(s.wordTimed(s.parseLrc('[00:01]<0,900>甲乙<900,10> ')), false)
    assert.equal(s.wordTimed(s.parseLrc('[00:01]<0,200>甲<0,200>乙')), false)
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10), ncm(10), ncm(11)))
    s.reply('v1?id=10', { lrc: { lyric: single } })
    assert.equal(s.lookupPending, false)
    assert.equal(s.lines.length, 2)
    s.reply('ncmMusicId=10', null, 404)
    s.reply('v1?id=11', { yrc: { lyric: yrc.split('\n')[0] }, lrc: { lyric: line } })
    assert.equal(s.lines.length, 2)
    s.reply('ncmMusicId=11', null)
    assert.equal(s.request.method, 'POST')
    assert.equal(JSON.parse(s.request.body).request.param.query, 'Sample Lyra')
    s.reply('musicu.fcg', qq)
    s.reply('songmid=m21', { lyric: words.split('\n')[0] + '\n[01:20]丙丁' })
    assert.equal(s.selected.coverage, .5)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', ttml)
    assert.equal(s.request, null)
    assert.equal(s.selected.complete, true)
    assert.equal(s.lines[1].timedUnits.length, 2)
})

test('a complete native response stops lookup and is reused only for a matching duration', () => {
    const s = fixture({ neteaseApi: 'https://test.invalid' })
    s.startOnline()
    s.reply('test.invalid/cloudsearch', search(ncm(9)))
    s.reply('test.invalid/lyric/new', { yrc: { lyric: yrc }, lrc: { lyric: line } })
    assert.equal(s.request, null)
    const rows = s.lines
    s.refresh()
    assert.equal(s.lines, rows)
    s.duration = 150
    s.refresh()
    assert.equal(s.lines.length, 0)
})

test('LX examines linked IDs offline and a manual file retains absolute priority', () => {
    const s = fixture({ fetchOnline: false })
    s.resolveCache({ candidates: [{ lyric: line }, { lyric: words, translation: line, romanization: line }] })
    assert.equal(s.selected.complete, true)
    assert.equal(s.translationLines.length, 2)
    assert.equal(s.romanizationLines.length, 2)
    s.FileStore = { exists: () => true, read: () => line }
    s.refresh()
    assert.equal(s.wordTimed(s.lines), false)
    s.resolveCache({ lyric: line })
    assert.equal(s.calls.length, 0)
})

test('a paused LX hit stays visible through resume, timeouts, rate limiting and failed upgrades', () => {
    const s = fixture({ playing: false })
    s.resolveCache({ lyric: single })
    const rows = s.lines
    assert.equal(s.waitingForPlayback, true)
    assert.equal(s.request, null)
    s.playing = true
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10), ncm(12, 104000)))
    const expired = s.request
    s.expire()
    assert.equal(expired.aborted, true)
    expired.reply({ yrc: { lyric: yrc } })
    s.reply('ncmMusicId=10', null, 429)
    s.reply('musicu.fcg', qq)
    s.reply('songmid=m21', null, 503)
    assert.equal(s.request, null)
    assert.equal(s.lines, rows)
    assert.equal(s.cache.get('key').lines, rows)
})

test('AMLL broadens an empty search and skips IDs already tried', () => {
    const s = fixture()
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    s.reply('ncmMusicId=10', null)
    s.reply('musicu.fcg', { code: 2001 })
    s.reply('artistName=Lyra', { data: { items: [] } })
    s.reply('search?musicName=Sample&pageSize=', { data: { items: [
        { musicNames: ['Sample'], artistNames: ['Lyra'], ncmMusicIds: [10], qqMusicIds: ['m22'] }
    ] } })
    s.reply('qqMusicId=m22', ttml)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('a trusted pure-music verdict stops a miss but never clears existing lyrics', () => {
    for (const cached of ['', line]) {
        const s = fixture()
        s.resolveCache({ lyric: cached })
        s.reply('cloudsearch', search(ncm(10)))
        s.reply('v1?id=10', { pureMusic: true })
        if (cached) {
            assert.equal(s.lines.length, 2)
            assert.ok(s.request.url.includes('musicu'))
        } else {
            assert.equal(s.lookupPending, false)
            assert.equal(s.request, null)
        }
    }
})

test('a track change revokes the previous response even when abort triggers a callback', () => {
    const s = fixture()
    s.startOnline()
    const previous = s.request
    s.cancel()
    s.trackKey = 'other'
    s.startOnline()
    const next = s.request
    previous.reply(search(ncm(10)))
    assert.equal(s.request, next)
    assert.equal(s.calls.length, 2)
})

test('Folia is opt-in, guards recording identity and skips synthetic word arrays', () => {
    for (const [artist, wordByWord] of [['Lyra', true], ['Other', true], ['Lyra', false]]) {
        const s = fixture({ useFolia: true })
        s.startOnline()
        assert.equal(s.request.url, 'http://127.0.0.1:32109/v1/lyric')
        s.reply('lyric', snapshot(artist, wordByWord))
        assert.equal(s.lines.length, artist === 'Lyra' ? 2 : 0)
        assert.equal(s.request === null, artist === 'Lyra' && wordByWord)
    }
})

test('LRCLIB and Kuwo remain available after complete misses', () => {
    const s = fixture()
    s.startOnline()
    s.reply('cloudsearch', null)
    s.reply('musicu.fcg', null)
    s.reply('smartbox', null)
    s.reply('lyrics/search', null)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', syncedLyrics: '[02:00]甲乙', plainLyrics: '甲乙' }])
    s.reply('search.kuwo.cn', { abslist: [{ SONGNAME: 'Sample', ARTIST: 'Lyra', MUSICRID: 'MUSIC_99' }] })
    s.reply('musicId=99', { data: { lrclist: [{ time: '1', lineLyric: '甲乙' }] } })
    assert.equal(s.lines[0].words, '甲乙')
    assert.equal(s.plainLyrics, '')
    assert.equal(s.request, null)
})

test('a preview cannot suppress the full recording or stop the lookup', () => {
    const s = fixture()
    s.resolveCache({ lyric: words.split('\n')[0] })
    assert.equal(s.selected.short, true)
    assert.equal(s.selected.complete, false)
    s.reply('cloudsearch', search(ncm(10)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    assert.equal(s.lines.length, 2)
    s.reply('ncmMusicId=10', ttml)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('a stronger metadata match can replace weak timing and skip weak upgrades', () => {
    const s = fixture({ target: { ...target, album: 'Disc' } })
    assert.equal(s.offer({ lines: s.parseLrc(words) }, false), false)
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10, 104000)))
    s.reply('cloudsearch', search(ncm(11)))
    s.reply('v1?id=11', { yrc: { lyric: yrc } })
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('rate limiting skips further NetEase calls and preserves available AMLL IDs', () => {
    for (const [code, status] of [[-460, 200], [-462, 200], [405, 200], [429, 200], [null, 429]]) {
        const s = fixture({ neteaseApi: 'https://test.invalid' })
        s.startOnline()
        s.reply('cloudsearch', search(ncm(10), ncm(11)))
        s.reply('lyric/new', { code }, status)
        s.reply('ncmMusicId=10', null)
        s.reply('musicu.fcg', qq)
        assert.equal(s.calls.filter(call => call.url.includes('test.invalid')).length, 2)
    }
})

test('AMLL broadens an unusable match and stops when throttled', () => {
    const s = fixture()
    s.resolveCache({ lyric: line })
    s.reply('cloudsearch', null, 429)
    s.reply('musicu.fcg', null, 429)
    s.reply('artistName=Lyra', { data: { items: [
        { musicNames: ['Sample (Live)'], artistNames: ['Lyra'], ncmMusicIds: [10] }
    ] } })
    s.reply('search?musicName=Sample&pageSize=', null, 429)
    assert.equal(s.request, null)
    assert.equal(s.lines.length, 2)
})

function snapshot(artist = 'Lyra', wordByWord = true) {
    return { title: 'Sample', artist, offset: 0, wordByWord,
        lines: [1, 80].map(startTime => ({ startTime, endTime: startTime + 1, text: '甲乙', words: [
            { text: '甲', startTime, endTime: startTime + .5 },
            { text: '乙', startTime: startTime + .5, endTime: startTime + 1 }
        ] })) }
}

test('a delayed Folia snapshot gets one retry and stays out of the recording cache', () => {
    for (const initial of [null, snapshot('Lyra', false)]) {
        const s = fixture({ useFolia: true })
        s.resolveCache({ lyric: line })
        s.reply('v1/lyric', initial)
        s.reply('cloudsearch', null)
        s.reply('musicu.fcg', null, 429)
        s.reply('lyrics/search', null)
        s.reply('v1/lyric', snapshot())
        assert.equal(s.request, null)
        assert.equal(s.selected.complete, true)
        assert.equal(s.cache.size, 0)
    }
})

test('isolated cues stay provisional and a late duration invalidates unchecked results', () => {
    const s = fixture()
    s.resolveCache({ lyric: words.split('\n')[1] })
    assert.equal(s.selected.complete, false)
    assert.ok(s.request.url.includes('cloudsearch'))
    s.cancel()
    s.duration = 0
    s.resolveCache({ lyric: words.replace('01:20', '00:04') })
    assert.equal(s.cache.get('key').selected.complete, true)
    let scheduled = false
    s.lookup.restart = () => { scheduled = true }
    s.duration = 100
    s.refresh()
    assert.equal(s.lines.length, 0)
    assert.equal(scheduled, true)
})

test('keep the valid NetEase variant when the other overruns the recording', () => {
    const s = fixture()
    for (const [lrc, timed, expected] of [
        [line, yrc + '\n[180000,500](180000,500,0)尾', false],
        [line + '\n[03:00]尾', yrc, true]
    ]) {
        const result = s.neteaseTracks({ lrc: { lyric: lrc }, yrc: { lyric: timed } })
        assert.equal(result.lines.length, 2)
        assert.equal(s.wordTimed(result.lines), expected)
    }
})

test('whole-line YRC retains its end times when LRC is equally complete', () => {
    const s = fixture()
    const timed = '[1000,400](1000,400,0)甲乙\n[80000,500](80000,500,0)丙丁'
    const track = s.neteaseTracks({ yrc: { lyric: timed }, lrc: { lyric: line } })
    assert.equal(s.offer(track), false)
    assert.equal(s.displayLines[0].estimated, true)
    assert.equal(s.displayLines[0].units.at(-1).end, .4)
})

test('QQ keeps two distinct candidates and checks AMLL even after a lyric rate limit', () => {
    for (const [status, code] of [[429, 0], [200, 2001]]) {
        const s = fixture()
        const response = structuredClone(qq)
        const items = response.request.data.body.item_song
        items.push(items[0], { ...items[0], id: 22, mid: 'm22' })
        assert.deepEqual(Array.from(s.qqCandidates(response), item => item.id), ['21', '22'])
        s.searchQQ()
        s.reply('musicu.fcg', response)
        s.reply('songmid=m21', { code }, status)
        s.reply('qqMusicId=m21', null)
        s.reply('qqMusicId=21', null)
        assert.ok(s.request.url.includes('lyrics/search'))
    }
})

test('AMLL retains translation and romanization only for the same recording ID', () => {
    for (const same of [true, false]) {
        const s = fixture()
        s.startOnline()
        s.reply('cloudsearch', search(ncm(10), ncm(11)))
        s.reply('v1?id=10', { lrc: { lyric: line }, tlyric: { lyric: '[00:01]一二' },
            romalrc: { lyric: '[00:01]jia yi' } })
        if (!same) {
            s.reply('ncmMusicId=10', null)
            s.reply('v1?id=11', { lrc: { lyric: line } })
        }
        s.reply(same ? 'ncmMusicId=10' : 'ncmMusicId=11', ttml)
        assert.equal(s.selected.complete, true)
        assert.equal(s.translationLines[0]?.words, same ? '一二' : undefined)
        assert.equal(s.romanizationLines[0]?.words, same ? 'jia yi' : undefined)
    }
})

test('a tentative platform fallback may acquire timing under its own ID', () => {
    const s = fixture()
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10, 104000)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    s.reply('ncmMusicId=10', ttml)
    assert.equal(s.selected.marks, 2)
    assert.equal(s.selected.confident, false)
    assert.ok(s.request.url.includes('musicu.fcg'))
})

test('AMLL retries one alternate ID for the same upload unless throttled', () => {
    for (const status of [404, 429]) {
        const s = fixture()
        s.offer({ lines: s.parseLrc(line) })
        s.searchAmll(Match.amllQueries(target))
        s.reply('lyrics/search', { data: { items: [
            { musicNames: ['Sample'], artistNames: ['Lyra'], ncmMusicIds: [10], qqMusicIds: ['m22'] }
        ] } })
        s.reply('ncmMusicId=10', null, status)
        if (status === 404)
            s.reply('qqMusicId=m22', ttml)
        assert.equal(s.selected.complete, status === 404)
        assert.equal(s.request, null)
    }
})

test('repeated lines release at the first cue and an LX batch displays the winner immediately', () => {
    const s = fixture({ MediaStore: { playhead: 1.5 } })
    const repeated = words.replace('丙', '甲').replace('丁', '乙')
    s.offer({ lines: s.parseLrc(line) })
    s.offer({ lines: s.parseLrc(repeated.replace('01:20', '01:10')) })
    assert.equal(s.holdEnd, 70)
    assert.equal(s.displayLines[0].estimated, true)
    s.clearLyrics()
    s.resolveCache({ candidates: [{ lyric: line }, { lyric: repeated }] })
    assert.equal(s.heldLines, null)
    assert.equal(s.displayLines[0].estimated, false)
})
