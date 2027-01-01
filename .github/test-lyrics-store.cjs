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
const Qt = {
    atob: value => Buffer.from(value, 'base64').toString('utf8'),
    btoa: value => Buffer.from(value, 'utf8').toString('base64')
}
const Ttml = library('LyricsTtml.js')
const Native = library('LyricsNative.js', { Qt, Ttml })
const QQ = library('LyricsQQ.js', { Qt })
const Kugou = library('LyricsKugou.js', { Match })
const Codec = require('../widgets/Shared/LyricsCodec.mjs')

// Exercise the actual lookup functions, including asynchronous request ownership.
// The QML bindings and rendering are covered by the Windows smoke test.
const qml = source('LyricsStore.qml')
const dashboard = new vm.Script(qml.split('readonly property var dashboardLines: ')[1].split(/\r?\n\r?\n/)[0])
const functions = qml.slice(qml.indexOf('    function scheduleRefresh()'), qml.indexOf('    readonly property Timer refreshTimer:'))
    + qml.slice(qml.indexOf('    function cancel()'), qml.indexOf('    readonly property Process'))
    .replace(/: (?:bool|real|string|var|int)\b/g, '')
const timeout = qml.slice(qml.indexOf('    readonly property Timer timeout:')).match(/onTriggered: \{([^}]+)\}/)[1]
const target = { title: 'Sample', artists: ['Lyra'], album: '', duration: 100 }
const line = '[00:01.00]甲乙\n[01:20.00]丙丁'
const single = '[00:01.00]<00:01.00>甲乙\n[01:20.00]丙丁'
const words = '[00:01.00]<0,400>甲<400,500>乙\n[01:20.00]<0,250>丙<250,300>丁'
const yrc = '[1000,900](1000,400,0)甲(1400,500,0)乙\n[80000,550](80000,250,0)丙(80250,300,0)丁'
const ncm = (id, dt = 100000) => ({ id, name: target.title, ar: [{ name: 'Lyra' }], dt })
const search = (...songs) => ({ result: { songs } })
const rpc = data => ({ code: 0, request: { code: 0, data } })
const qqSong = { id: 21, mid: 'm21', title: 'Sample', singer: [{ name: 'Lyra' }], interval: 100 }
const duet = { ...qqSong, singer: [{ name: 'Lyra' }, { name: 'Vega' }] }
const bilingualDuet = { ...duet, title: '样本', name: 'Sample' }
const qqSearch = (...item_song) => rpc({ body: { item_song } })
const qq = qqSearch(qqSong)
const qrc = '<QrcInfos><Lyric_1 LyricType="1" LyricContent="[1000,900]甲(1000,400)乙(1400,500)&#10;'
    + '[80000,550]丙(80000,250)丁(80250,300)"/></QrcInfos>'
const hit = { id: 31, accesskey: 'aB3', singer: 'Lyra', song: 'Sample', duration: 100000 }
const index = (...candidates) => ({ status: 200, errcode: 200, candidates })
const download = text => ({ status: 200, error_code: 0, contenttype: 1, content: Qt.btoa(text) })
const krc = '[language:' + Qt.btoa(JSON.stringify({ content: [
    { type: 0, lyricContent: [['jia', 'yi'], ['bing', 'ding']] },
    { type: 1, lyricContent: [['一二'], ['三四']] }
] })) + ']\n[1000,900]<0,400,0>甲<400,500,0>乙\n[80000,550]<0,250,0>丙<250,300,0>丁'
const ttml = { status: 200, data: { lyrics: '<tt><body><p begin="1s" end="2s">'
    + '<span begin="1s" end="1.4s">甲</span><span begin="1.4s" end="2s">乙</span></p>'
    + '<p begin="80s"><span begin="80s" end="80.3s">丙</span><span begin="80.3s" end="81s">丁</span></p></body></tt>' } }
const partialTtml = { status: 200, data: { lyrics:
    ttml.data.lyrics.replace(/<p begin="80s">.*?<\/p>/, '<p begin="80s">丙丁</p>') } }

function fixture(options = {}) {
    const calls = []
    class Request {
        static DONE = 4
        open(method, url) { Object.assign(this, { method, url }) }
        setRequestHeader() {}
        send(body) { this.body = body; calls.push(this) }
        abort() { this.aborted = true; this.reply(null, 0) }
        reply(data, status = 200) {
            this.replyRaw(JSON.stringify(data), status)
        }
        replyRaw(responseText, status = 200) {
            Object.assign(this, { status, readyState: Request.DONE, responseText })
            this.onreadystatechange()
        }
    }
    const timer = { restart() {}, stop() {} }
    const s = vm.createContext({
        Match, Timing, Selection, QQ, Kugou, Native, Codec, Qt, Ttml, XMLHttpRequest: Request,
        MediaStore: { playhead: 0 }, FileStore: { exists: () => false },
        localCache: {}, lookup: timer, timeout: { ...timer }, calls, providerFailures: new Map(),
        target, artist: 'Lyra', duration: 100, leadArtist: 'Lyra', query: 'Sample%20Lyra',
        track: 'Lyra - Sample', trackKey: 'key', cache: new Map(), lyricsDirectory: '.',
        enabled: true, fetchOnline: true, readLxCache: false, playing: true,
        preferredSource: 'netease', remainingSources: [],
        neteaseApi: '', request: null, lookupPending: true, retryLocalCache: false, ...options
    })
    s.store = s
    s.refreshTimer = { restart: () => s.refresh() }
    const metadata = s.target
    Object.defineProperty(s, 'target', { get: () => ({ ...metadata, duration: s.duration }) })
    Object.defineProperty(s, 'displayLines', { get: () =>
        s.heldLines || Timing.prepare(s.lines, s.romanizationLines, s.duration) })
    Object.defineProperty(s, 'dashboardLines', { get: () => dashboard.runInContext(s) })
    vm.runInContext(functions + '\nfunction expire() {' + timeout + '}', s, { filename: 'LyricsStore.qml' })
    s.clearLyrics()
    s.reply = (part, data, status) => {
        assert.ok(s.request, 'expected ' + part + ', got no request')
        assert.ok(s.request.url.includes(part), s.request.url + ' should contain ' + part)
        s.request.reply(data, status)
    }
    s.replyRpc = (method, data, status) => {
        assert.equal(s.request?.method, 'POST', 'expected QQ ' + method + ', got ' + s.request?.url)
        const request = JSON.parse(s.request.body).request
        assert.equal(request.method, method)
        s.reply('musicu.fcg', data, status)
        return request.param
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
    const param = s.replyRpc('DoSearchForQQMusicLite', qq)
    assert.equal(param.query, 'Sample Lyra')
    s.replyRpc('GetPlayLyricInfo', null)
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

test('cached timing is rechecked at the current duration without resetting the retry window', () => {
    let now = 0
    let retries = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => retries++
    const track = { lines: s.parseLrc(words.replace('01:20', '01:00')), sourceIds: ['qqMusicId:m21'] }
    assert.equal(s.offer(track), true)
    s.finish()
    const cached = s.cache.get(s.trackKey)
    assert.equal(cached.selected.end, 60.55)
    s.duration = 104
    now = 59999
    s.refresh()
    assert.equal(s.lines, track.lines)
    assert.equal(s.selected.complete, false)
    assert.equal(s.selected.confident, true)
    assert.deepEqual(s.selected.sourceIds, track.sourceIds)
    assert.equal(cached.selected.complete, true)
    assert.equal(retries, 0)
    now = 60000
    s.refresh()
    assert.equal(retries, 1)
})

test('a shorter duration cannot promote tentative lyrics or restore out-of-range cues', () => {
    const s = fixture()
    s.offer({ lines: s.parseLrc(words) }, false)
    s.finish()
    s.duration = 96
    s.refresh()
    assert.equal(s.selected.confident, false)
    assert.equal(s.selected.complete, false)
    s.duration = 100
    s.offer({ lines: s.parseLrc(words.replace('01:20', '01:48')) })
    s.finish()
    s.duration = 96
    s.refresh()
    assert.equal(s.lines.length, 0)
    assert.equal(s.selected, null)
})

test('cached NetEase and linked AMLL timing must still match the recording', () => {
    for (const linked of [false, true]) {
        let now = 0
        const s = fixture({ Date: { now: () => now } })
        s.startOnline()
        s.reply('cloudsearch', search(ncm(10, 97000)))
        s.reply('v1?id=10', linked ? { lrc: { lyric: line } } : { yrc: { lyric: yrc } })
        if (linked)
            s.reply('ncmMusicId=10', ttml)
        assert.equal(s.selected.complete, true)
        let retries = 0
        s.lookup.restart = () => retries++
        now = 61000
        s.duration = 101
        s.refresh()
        assert.equal(s.selected.confident, false)
        assert.equal(s.selected.complete, false)
        assert.equal(retries, 1)
        s.duration = 104
        s.refresh()
        assert.equal(s.lines.length, 0)
        assert.equal(s.selected, null)
        assert.equal(retries, 2)
    }
})

function checkAmllRetry(linked) {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    if (linked) {
        s.reply('v1?id=10', { lrc: { lyric: line } })
        s.reply('ncmMusicId=10', null, 404)
        s.replyRpc('DoSearchForQQMusicLite', null)
        s.reply('smartbox', null)
        s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10], qqMusicIds: ['m21'] }] } })
        s.reply('qqMusicId=m21', ttml)
    } else {
        s.reply('v1?id=10', { yrc: { lyric: yrc } })
    }
    assert.equal(s.selected.complete, true)
    now = 61000
    s.duration = 101
    s.refresh()
    s.reply('cloudsearch', null, 429)
    s.reply('musicu.fcg', null, 429)
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10] }] } })
    s.reply('ncmMusicId=10', ttml)
    assert.equal(s.selected.confident, false)
    assert.equal(s.selected.complete, false)
    s.reply('man=yes', null, 429)
    s.duration = 104
    s.refresh()
    assert.equal(s.lines.length, 0)
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10] }] } })
    if (s.request?.url.includes('lyrics/get'))
        s.reply('ncmMusicId=10', ttml)
    assert.equal(s.lines.length, 0)
}

test('an AMLL retry after a native cache hit keeps the recording check', () => checkAmllRetry(false))
test('an AMLL retry after a cache hit under another ID keeps the recording check', () => checkAmllRetry(true))

test('a duration change before the first lookup finishes keeps rejected IDs out of AMLL', () => {
    for (const duration of [104, 108]) {
        const s = fixture()
        s.scheduleRefresh = () => s.refresh()
        s.lookup.restart = () => s.startOnline()
        s.refresh()
        s.reply('cloudsearch', search(ncm(10, 97000)))
        s.reply('v1?id=10', { lrc: { lyric: line } })
        const previous = s.request
        s.duration = duration
        s.checkDuration()
        assert.equal(previous.aborted, true)
        s.reply('cloudsearch', null, 429)
        s.reply('musicu.fcg', null, 429)
        s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10] }] } })
        if (s.request?.url.includes('lyrics/get'))
            s.reply('ncmMusicId=10', ttml)
        assert.equal(s.lines.length, 0)
    }
})

test('switching tracks during a first lookup retains rejected QQ aliases without caching a miss', () => {
    const s = fixture({ preferredSource: 'qq' })
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    s.reply('smartbox', null, 429)
    const pending = s.request
    assert.match(pending.url, /cloudsearch/)
    s.trackKey = 'other'
    s.refresh()
    assert.equal(pending.aborted, true)
    assert.equal(s.cache.get('key')?.at, undefined)
    assert.equal(s.recordingsById.size, 0)
    s.trackKey = 'key'
    s.refresh()
    assert.equal(s.coolingDown('qq'), true)
    s.reply('cloudsearch', null)
    for (const id of ['m21', '21']) {
        s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: [id] }] } })
        if (s.request?.url.includes('lyrics/get'))
            s.reply('qqMusicId=' + id, ttml)
        assert.equal(s.selected, null)
    }
    s.reply('man=yes', null, 429)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, syncedLyrics: line }])
    assert.equal(s.request, null)
    s.refresh()
    assert.equal(s.selected.marks, 0)
    assert.equal(s.calls.some(call => call.url.includes('lyrics/get')), false)
})

test('interrupted lookups share the track limit and forget their IDs when settings clear the cache', () => {
    const s = fixture()
    for (let i = 0; i < 49; i++) {
        s.trackKey = 'track' + i
        s.refresh()
        s.qqCandidates(qqSearch({ ...qqSong, interval: 130 }))
    }
    assert.equal(s.cache.size, 48)
    assert.equal(s.cache.has('track0'), false)
    assert.equal(s.cache.get('track1').recordingsById.get('qqMusicId:21').recordings[0].duration, 130)
    s.cache.clear()
    s.refresh()
    assert.equal(s.recordingsById.size, 0)
    assert.equal(s.cache.size, 0)
})

test('a cached NetEase fallback also remembers the rejected QQ recording during cooldown', () => {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    s.reply('ncmMusicId=10', null)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    s.reply('smartbox', null, 429)
    s.reply('lyrics/search', null)
    s.reply('man=yes', null, 429)
    const rows = s.lines
    // Returning to this track must restore the rejected QQ group from
    // the cache as well as the NetEase group that supplied the lyrics.
    s.trackKey = 'other'
    s.clearLyrics()
    s.trackKey = 'key'
    now = 61000
    s.refresh()
    s.reply('cloudsearch', null)
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    if (s.request?.url.includes('lyrics/get'))
        s.reply('qqMusicId=m21', ttml)
    assert.equal(s.lines, rows)
})

function retryTentativeNetease(cached) {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10, 104000)))
    s.reply('v1?id=10', cached)
    s.reply('ncmMusicId=10', null)
    s.replyRpc('DoSearchForQQMusicLite', null)
    s.reply('smartbox', null)
    s.reply('lyrics/search', null)
    s.reply('man=yes', null, 429)
    now = 61000
    s.duration = 104
    s.refresh()
    assert.equal(s.selected.confident, false)
    s.reply('cloudsearch', search(ncm(10, 104000)))
    return s
}

test('a fresh exact NetEase match can complete a previously tentative cache hit', () => {
    const s = retryTentativeNetease({ lrc: { lyric: line } })
    s.reply('v1?id=10', { yrc: { lyric: yrc } })
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('a fresh match confirms cached YRC even when the provider now returns only LRC', () => {
    const s = retryTentativeNetease({ yrc: { lyric: yrc } })
    s.reply('v1?id=10', { lrc: { lyric: line } })
    assert.equal(s.selected.complete, true)
    assert.equal(s.selected.marks, 2)
    assert.equal(s.request, null)
})

function retryTentativeQQ(retrySong = qqSong) {
    let now = 0
    const song = qqSearch({ ...qqSong, interval: 104 })
    const s = fixture({ preferredSource: 'qq', Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.replyRpc('DoSearchForQQMusicLite', song)
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    s.reply('songmid=m21', null)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', null)
    s.reply('cloudsearch', null)
    s.reply('lyrics/search', null)
    s.reply('man=yes', null, 429)
    now = 61000
    s.duration = 104
    s.refresh()
    assert.equal(s.selected.confident, false)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...retrySong, interval: 104 }))
    return s
}

test('a failed QQ detail request stops when a mid-only match has confirmed cached QRC', () => {
    const s = retryTentativeQQ({ ...qqSong, id: undefined })
    const count = s.calls.length
    assert.equal(s.selected.complete, true)
    s.replyRpc('get_song_detail_yqq', null, 503)
    assert.equal(s.calls.length, count)
    assert.equal(s.request, null)
    assert.equal(s.cache.get(s.trackKey).selected.complete, true)
})

for (const provider of ['qq', 'netease']) {
    for (const status of [503, 429, 200]) {
        test(provider + ' keeps confirmed timing and stops on an empty HTTP ' + status + ' response', () => {
            const s = provider === 'qq' ? retryTentativeQQ() : retryTentativeNetease({ yrc: { lyric: yrc } })
            const count = s.calls.length
            assert.equal(s.selected.complete, true)
            if (provider === 'qq')
                s.replyRpc('GetPlayLyricInfo', status === 200 ? rpc({}) : null, status)
            else
                s.reply('v1?id=10', status === 200 ? {} : null, status)
            assert.equal(s.coolingDown(provider), status === 429)
            if (status === 503)
                assert.equal(s.providerFailures.get(provider).count, 1)
            assert.equal(s.calls.length, count)
            assert.equal(s.request, null)
            assert.equal(s.cache.get(s.trackKey).selected.complete, true)
            assert.equal(s.selected.marks, 2)
        })
    }
}

test('a temporary duration correction does not permanently demote a trusted fallback', () => {
    const s = fixture({ lookupDuration: 100 })
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    const rows = s.lines
    const pending = s.request
    for (const duration of [101, 100]) {
        s.duration = duration
        s.checkDuration()
        assert.equal(s.request, pending)
        assert.equal(s.selected.confident, duration === 100)
    }
    s.reply('ncmMusicId=10', null)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 104 }))
    s.reply('smartbox', null)
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    assert.match(s.request.url, /lyrics\/search/)
    assert.equal(s.lines, rows)
})

function checkTimingRecovery(upgrade) {
    const s = fixture({ lookupDuration: 100 })
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    if (upgrade)
        s.reply('v1?id=10', { lrc: { lyric: line } })
    s.duration = 101
    s.checkDuration()
    if (upgrade) {
        s.reply('ncmMusicId=10', ttml)
    } else {
        s.reply('v1?id=10', { yrc: { lyric: yrc } })
        s.reply('ncmMusicId=10', null, 404)
    }
    assert.equal(s.selected.confident, false)
    assert.equal(s.wordTimed(s.lines), true)
    s.duration = 100
    s.checkDuration()
    s.replyRpc('DoSearchForQQMusicLite', qq)
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: line }))
    assert.equal(s.request, null)
    assert.equal(s.wordTimed(s.lines), true)
    assert.equal(s.selected.complete, true)
}

test('a same-ID timing upgrade during a temporary duration change can regain trust', () => checkTimingRecovery(true))
test('a first YRC response during a temporary duration change can regain trust', () => checkTimingRecovery(false))

test('a KRC downloaded during a temporary duration change survives a later QQ line result', () => {
    const s = fixture({ preferredSource: 'kugou', lookupDuration: 100 })
    s.startOnline()
    s.reply('man=yes', index({ ...hit, duration: 97000 }))
    s.duration = 101
    s.checkDuration()
    s.reply('fmt=krc', download(krc))
    assert.equal(s.selected.confident, false)
    s.duration = 100
    s.checkDuration()
    s.reply('songsearch.kugou.com', null)
    s.replyRpc('DoSearchForQQMusicLite', qq)
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: line }))
    assert.equal(s.request, null)
    checkNativeTrack(s)
})

test('an LX fallback stays visible until a pending KRC regains its original confidence', () => {
    const s = fixture({ preferredSource: 'kugou', lookupDuration: 100 })
    s.resolveCache({ lyric: line })
    const lx = s.lines
    s.reply('man=yes', index({ ...hit, duration: 97000 }))
    s.duration = 101
    s.checkDuration()
    s.reply('fmt=krc', download(krc))
    assert.equal(s.lines, lx)
    s.duration = 100
    s.checkDuration()
    assert.equal(s.selected.complete, true)
    assert.equal(s.translationLines[0].words, '一二')
    assert.equal(s.romanizationLines[0].words, 'jia yi')
})

test('duration recovery restores completed YRC over LX after temporary ineligibility', () => {
    const s = fixture({ lookupDuration: 100 })
    s.resolveCache({ lyric: line })
    const lx = s.lines
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { yrc: { lyric: yrc }, ytlrc: { lyric: line } })
    const timed = s.lines
    assert.equal(s.request, null)
    const count = s.calls.length
    for (const duration of [103, 100, 103, 100]) {
        s.duration = duration
        s.checkDuration()
        assert.equal(s.lines, duration === 100 ? timed : lx)
        assert.equal(s.selected.marks, duration === 100 ? 2 : 0)
        assert.equal(s.translationLines.length, duration === 100 ? 2 : 0)
        assert.equal(s.request, null)
        assert.equal(s.calls.length, count)
    }
})

function pendingQrcWithCachedLines() {
    const s = fixture()
    s.scheduleRefresh = () => s.refresh()
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { lrc: { lyric: line } })
    s.reply('ncmMusicId=10', null)
    s.reply('musicu.fcg', null, 429)
    s.reply('lyrics/search', null)
    s.reply('man=yes', null, 429)
    assert.equal(s.request, null)
    s.providerFailures.clear()
    s.duration = 103
    s.checkDuration()
    s.reply('cloudsearch', null)
    s.replyRpc('DoSearchForQQMusicLite', qq)
    return s
}

test('recovering cached line timing keeps an in-flight QQ word upgrade', () => {
    const s = pendingQrcWithCachedLines()
    const pending = s.request
    s.duration = 100
    s.checkDuration()
    assert.equal(s.lines, s.cache.get(s.trackKey).lines)
    assert.equal(s.lookupPending, false)
    assert.equal(s.request, pending)
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(s.selected.complete, true)
    assert.equal(s.cache.get(s.trackKey).selected.marks, 2)
    assert.equal(s.request, null)
})

test('a manual LRC still cancels a pending upgrade when cached lines recover', () => {
    const s = pendingQrcWithCachedLines()
    const pending = s.request
    s.FileStore = { exists: () => true, read: () => '[00:01]Manual' }
    s.duration = 100
    s.checkDuration()
    assert.equal(pending.aborted, true)
    pending.reply(rpc({ lyric: qrc }))
    assert.equal(s.lines[0].words, 'Manual')
    assert.equal(s.selected, null)
})

function suspendedYrc(playing) {
    const s = fixture()
    s.scheduleRefresh = () => s.refresh()
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { yrc: { lyric: yrc }, ytlrc: { lyric: line } })
    assert.equal(s.selected.complete, true)
    s.playing = playing
    s.duration = 103
    s.checkDuration()
    assert.equal(s.selected, null)
    assert.equal(s.waitingForPlayback, !playing)
    return s
}

function finishSuspendedRetry(s, syncedLyrics) {
    for (const part of ['musicu.fcg', 'smartbox', 'lyrics/search', 'man=yes', 'songsearch.kugou.com'])
        s.reply(part, null, 404)
    if (syncedLyrics) {
        s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, syncedLyrics }])
    } else {
        s.reply('lrclib.net', null, 404)
        s.reply('search.kuwo.cn', null, 404)
    }
    assert.equal(s.request, null)
}

function suspendFirstLookup() {
    const s = fixture()
    s.scheduleRefresh = () => s.refresh()
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { lrc: { lyric: line }, tlyric: { lyric: line } })
    const pending = s.request
    assert.match(pending.url, /ncmMusicId=10/)
    s.duration = 103
    s.checkDuration()
    assert.equal(pending.aborted, true)
    assert.equal(s.cache.get(s.trackKey).at, undefined)
    assert.equal(s.lines.length, 0)
    return s
}

test('line timing from an interrupted first lookup survives an empty retry', () => {
    const s = suspendFirstLookup()
    s.reply('cloudsearch', null, 429)
    finishSuspendedRetry(s)
    const count = s.calls.length
    s.duration = 100
    s.checkDuration()
    assert.equal(s.lines.length, 2)
    assert.equal(s.translationLines.length, 2)
    s.refresh()
    assert.equal(s.lines.length, 2)
    assert.equal(s.calls.length, count)
})

test('a conflicting retry rules out lyrics from the interrupted first lookup', () => {
    const s = suspendFirstLookup()
    s.reply('cloudsearch', search(ncm(10, 130000)))
    finishSuspendedRetry(s)
    s.duration = 100
    s.checkDuration()
    s.refresh()
    assert.equal(s.lines.length, 0)
    assert.equal(s.selected, null)
})

for (const kind of ['instrumental', 'plain text']) {
    test('paused YRC recovers when cached ' + kind + ' no longer matches', () => {
        const s = suspendedYrc(true)
        const original = s.cache.get(s.trackKey)
        if (kind === 'instrumental') {
            s.reply('cloudsearch', search(ncm(11, 106000)))
            s.reply('v1?id=11', { pureMusic: true })
            assert.ok(s.pureRecordings)
        } else {
            for (const part of ['cloudsearch', 'musicu.fcg', 'lyrics/search', 'man=yes'])
                s.reply(part, null, 429)
            s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 106, plainLyrics: '甲乙' }])
            s.reply('search.kuwo.cn', null, 404)
            assert.equal(s.plainLyrics, '甲乙')
        }
        assert.equal(s.request, null)
        const count = s.calls.length
        s.playing = false
        s.duration = 100
        s.checkDuration()
        assert.equal(s.selected?.complete, true)
        assert.equal(s.lines, original.lines)
        assert.equal(s.translationLines, original.translation)
        assert.equal(s.pureRecordings, null)
        assert.equal(s.plainLyrics, '')
        assert.equal(s.plainRecording, null)
        assert.equal(s.waitingForPlayback, false)
        s.refresh()
        assert.equal(s.lines, original.lines)
        assert.equal(s.calls.length, count)
    })
}

test('a still-valid instrumental verdict takes precedence over suspended timing', () => {
    const s = suspendedYrc(true)
    s.reply('cloudsearch', search(ncm(11, 102000)))
    s.reply('v1?id=11', { pureMusic: true })
    const count = s.calls.length
    s.duration = 100
    s.checkDuration()
    s.refresh()
    assert.ok(s.pureRecordings)
    assert.equal(s.selected, null)
    assert.equal(s.lines.length, 0)
    assert.equal(s.calls.length, count)
})

for (const fallback of [null, line]) {
    test('suspended YRC survives a completed retry with ' + (fallback ? 'LRCLIB lines' : 'no lyrics'), () => {
        for (const reload of [false, true]) {
            const s = suspendedYrc(true)
            const original = s.cache.get(s.trackKey)
            s.reply('cloudsearch', null, 404)
            finishSuspendedRetry(s, fallback)
            assert.equal(s.lines.length, fallback ? 2 : 0)
            const count = s.calls.length
            if (reload)
                s.refresh()
            s.duration = 100
            s.checkDuration()
            assert.equal(s.lines, original.lines)
            assert.equal(s.translationLines, original.translation)
            assert.equal(s.selected.complete, true)
            s.refresh()
            assert.equal(s.lines, original.lines)
            assert.equal(s.calls.length, count)
        }
    })
}

test('a conflict found during the completed retry rules out suspended YRC', () => {
    const s = suspendedYrc(true)
    s.reply('cloudsearch', search(ncm(10, 130000)))
    finishSuspendedRetry(s)
    s.duration = 100
    s.checkDuration()
    s.refresh()
    assert.equal(s.selected, null)
    assert.equal(s.lines.length, 0)
})

test('a paused track with no fallback restores cached YRC before playback resumes', () => {
    const s = suspendedYrc(false)
    const cached = s.cache.get(s.trackKey)
    s.duration = 100
    s.checkDuration()
    assert.equal(s.lines, cached.lines)
    assert.equal(s.selected.complete, true)
    assert.equal(s.translationLines, cached.translation)
    assert.equal(s.waitingForPlayback, false)
    assert.equal(s.lookupPending, false)
    assert.equal(s.calls.length, 2)
})

test('restoring YRC without a fallback cancels a pending line-only retry', () => {
    const s = suspendedYrc(true)
    s.reply('cloudsearch', null, 429)
    s.reply('musicu.fcg', null, 429)
    s.reply('lyrics/search', null, 429)
    s.reply('man=yes', null, 429)
    const pending = s.request
    assert.match(pending.url, /lrclib.net/)
    s.duration = 100
    s.checkDuration()
    pending.reply([{ trackName: 'Sample', artistName: 'Lyra', duration: 100, syncedLyrics: line }])
    assert.equal(s.selected.marks, 2)
    assert.equal(s.cache.get(s.trackKey).selected.marks, 2)
    assert.equal(pending.aborted, true)
    assert.equal(s.request, null)
})

test('duration recovery respects manual LRC and new conflicts with cached YRC', () => {
    const manual = suspendedYrc(false)
    manual.FileStore = { exists: () => true, read: () => line }
    manual.duration = 100
    manual.checkDuration()
    assert.equal(manual.lines.length, 2)
    assert.equal(manual.wordTimed(manual.lines), false)
    const rows = manual.lines
    manual.duration = 101
    manual.checkDuration()
    assert.equal(manual.lines, rows)

    const conflict = suspendedYrc(true)
    conflict.reply('cloudsearch', search(ncm(10, 130000)))
    const pending = conflict.request
    conflict.duration = 100
    conflict.checkDuration()
    assert.equal(conflict.request, pending)
    assert.equal(conflict.selected, null)
})

function temporaryLxFallback(temporary) {
    const s = fixture({ lookupDuration: 100 })
    s.resolveCache({ lyric: line })
    const lx = s.lines
    s.reply('cloudsearch', search(ncm(10, 97000)))
    s.reply('v1?id=10', { yrc: { lyric: yrc.split('\n')[0] + '\n[80000,550](80000,550,0)丙丁' } })
    assert.equal(s.selected.coverage, .5)
    const timed = s.lines
    const pending = s.request
    s.duration = temporary
    s.checkDuration()
    assert.equal(s.lines, lx)
    assert.equal(s.selected.marks, 0)
    assert.equal(s.request, pending)
    return { s, lx, timed, pending }
}

test('a new recording conflict rules out temporarily ineligible timing even after recovery', () => {
    const { s, lx } = temporaryLxFallback(103)
    s.reply('ncmMusicId=10', null)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    s.reply('smartbox', null)
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10], qqMusicIds: ['m21'] }] } })
    s.duration = 100
    s.checkDuration()
    assert.equal(s.lines, lx)
    assert.equal(s.selected.marks, 0)
})

for (const temporary of [101, 103]) {
    test('a pending YRC upgrade survives a duration change to ' + temporary + 's and back', () => {
        const { s, timed, pending } = temporaryLxFallback(temporary)
        s.duration = 100
        s.checkDuration()
        assert.equal(s.request, pending)
        assert.equal(s.lines, timed)
        s.reply('ncmMusicId=10', ttml)
        assert.equal(s.selected.complete, true)
        assert.equal(s.request, null)
    })

    test('YRC outranks LX again after lookup finishes at ' + temporary + 's', () => {
        const { s } = temporaryLxFallback(temporary)
        s.reply('ncmMusicId=10', null)
        s.reply('musicu.fcg', null, 429)
        s.reply('lyrics/search', null)
        s.reply('man=yes', null, 429)
        assert.equal(s.request, null)
        s.duration = 100
        s.checkDuration()
        assert.equal(s.selected.coverage, .5)
        s.refresh()
        assert.equal(s.selected.coverage, .5)
    })
}

test('a small duration update rechecks LX coverage without interrupting a valid lookup', () => {
    const s = fixture()
    s.refresh()
    s.resolveCache({ lyric: words.replace('01:20', '01:00') })
    assert.equal(s.selected.complete, true)
    const changed = qml.match(/onTargetChanged: \{([\s\S]*?)\n    \}/)[1]
    let scheduled = 0
    s.scheduleRefresh = () => { scheduled++; s.refresh() }
    s.duration = 104
    vm.runInContext(changed, s)
    assert.equal(s.selected.complete, false)
    assert.equal(s.lines.length, 2)
    s.startOnline()
    const pending = s.request
    s.duration = 104.01
    vm.runInContext(changed, s)
    assert.equal(s.request, pending)
    assert.equal(scheduled, 1)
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
    s.replyRpc('GetPlayLyricInfo', null)
    s.reply('songmid=m21', null, 503)
    s.reply('krcs.kugou.com/search', null, 429)
    assert.equal(s.request, null)
    assert.equal(s.lines, rows)
    assert.equal(s.cache.get('key').lines, rows)
})

test('resuming an empty lookup shows loading only until a fallback is available', () => {
    for (const kind of ['empty', 'timed', 'plain']) {
        const s = fixture({ playing: false })
        if (kind === 'plain')
            s.plainLyrics = '甲乙'
        s.resolveCache({ lyric: kind === 'timed' ? line : '' })
        assert.equal(s.lookupPending, false)
        s.playing = true
        s.startOnline()
        assert.ok(s.request)
        assert.equal(s.lookupPending, kind === 'empty')
        s.reply('cloudsearch', search(ncm(10)))
        s.reply('v1?id=10', { lrc: { lyric: line } })
        assert.equal(s.lookupPending, false)
    }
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

test('a pending pure-music verdict must still match before stopping the search', () => {
    for (const duration of [101, 104]) {
        const s = fixture({ lookupDuration: 100 })
        s.startOnline()
        s.reply('cloudsearch', search(ncm(10, 97000), ncm(11, 104000)))
        s.duration = duration
        s.checkDuration()
        s.reply('v1?id=10', { pureMusic: true })
        s.reply('v1?id=11', { yrc: { lyric: yrc } })
        assert.equal(s.selected.complete, true)
    }
})

test('a duration correction invalidates both active and cached pure-music verdicts', () => {
    for (const cached of [false, true]) {
        const s = fixture()
        s.scheduleRefresh = () => s.refresh()
        s.lookup.restart = () => s.startOnline()
        s.refresh()
        s.reply('cloudsearch', search(ncm(10, 97000)))
        s.reply('v1?id=10', { pureMusic: true })
        assert.equal(s.request, null)
        s.duration = 104
        if (cached)
            s.refresh()
        else
            s.checkDuration()
        s.reply('cloudsearch', search(ncm(11, 104000)))
        s.reply('v1?id=11', { yrc: { lyric: yrc } })
        assert.equal(s.selected.complete, true)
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

test('LRCLIB and Kuwo remain available after complete misses', () => {
    const s = fixture()
    s.startOnline()
    s.reply('cloudsearch', null)
    s.reply('musicu.fcg', null)
    s.reply('smartbox', null)
    s.reply('lyrics/search', null)
    s.reply('krcs.kugou.com/search', index())
    s.reply('songsearch.kugou.com', null)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', syncedLyrics: '[02:00]甲乙', plainLyrics: '甲乙' }])
    s.reply('search.kuwo.cn', { abslist: [{ SONGNAME: 'Sample', ARTIST: 'Lyra', MUSICRID: 'MUSIC_99' }] })
    s.reply('musicId=99', { data: { lrclist: [{ time: '1', lineLyric: '甲乙' }] } })
    assert.equal(s.lines[0].words, '甲乙')
    assert.equal(s.plainLyrics, '')
    assert.equal(s.request, null)
})

test('Kuwo accepts single-quoted search hits with escaped apostrophes and embedded quotes', () => {
    const title = 'It\'s "Blue" \\ 泡沫'
    const s = fixture({ target: { ...target, title } })
    s.searchKuwo()
    s.request.replyRaw(String.raw`{'abslist':[{'MUSICRID':'MUSIC_250775111','SONGNAME':'It\'s "Blue" \\ \u6ce1沫',
        'ARTIST':'Lyra','DURATION':'100',"ALBUM":"A's \"Side\""}]}`)
    s.reply('musicId=250775111', { data: { lrclist: [{ time: '1', lineLyric: '甲乙' }] } })
    assert.equal(s.lines[0].words, '甲乙')
    assert.equal(s.request, null)
})

test('Kuwo rejects executable and malformed search responses and keeps lyric JSON strict', () => {
    const hit = "{'abslist':[{'MUSICRID':'MUSIC_99','SONGNAME':'Sample','ARTIST':'Lyra'}]}"
    for (const raw of ['(store.executed = true, ' + hit + ')', hit.slice(0, -1), hit.replace('Lyra', "Lyra'")]) {
        const s = fixture()
        s.searchKuwo()
        s.request.replyRaw(raw)
        assert.equal(s.executed, undefined)
        assert.equal(s.request, null)
        assert.equal(s.calls.length, 1)
    }
    const s = fixture()
    s.searchKuwo()
    s.request.reply({ abslist: [{ SONGNAME: 'Sample', ARTIST: 'Lyra', MUSICRID: 'MUSIC_99' }] })
    s.request.replyRaw("{'data':{'lrclist':[{'time':'1','lineLyric':'甲乙'}]}}")
    assert.equal(s.lines.length, 0)
})

test('a failed upgrade preserves cached LRCLIB text until a replacement arrives', () => {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    const plain = text => [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, plainLyrics: text }]
    s.searchLrclib()
    s.reply('lrclib.net', plain('甲乙'))
    s.reply('search.kuwo.cn', null)
    now = 60000
    s.refresh()
    assert.equal(s.plainLyrics, '甲乙')
    s.startOnline()
    finishWithMisses(s, 503)
    assert.equal(s.plainLyrics, '甲乙')
    assert.equal(s.cache.get(s.trackKey).plain, '甲乙')
    for (const [text, expected] of [['   ', '甲乙'], ['丙丁', '丙丁']]) {
        s.searchLrclib()
        s.reply('lrclib.net', plain(text))
        s.reply('search.kuwo.cn', null)
        assert.equal(s.cache.get(s.trackKey).plain, expected)
    }
    s.offer({ lines: s.parseLrc(words) })
    assert.equal(s.plainLyrics, '')
})

function finishWithMisses(s, status = 404) {
    for (let i = 0; s.request && i < 15; i++)
        s.request.reply(null, status)
    assert.equal(s.request, null)
}

function checkMissCooldown(durations) {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.searchLrclib()
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 97, plainLyrics: 'example' }])
    s.reply('search.kuwo.cn', null)
    now = 5000
    s.duration = 103
    s.refresh()
    assert.equal(s.dashboardLines.length, 0)
    assert.match(s.request.url, /cloudsearch/)
    finishWithMisses(s)
    const count = s.calls.length
    const at = s.cache.get(s.trackKey).at
    assert.equal(at, now)
    for (const [i, duration] of durations.entries()) {
        now = at + [1, 30000, 59999][i]
        s.duration = duration
        s.checkDuration()
        s.enabled = false
        s.scheduleRefresh()
        s.enabled = true
        s.scheduleRefresh()
        assert.equal(s.calls.length, count)
        assert.equal(s.lookupPending, false)
        assert.equal(s.cache.get(s.trackKey).at, at)
    }
    s.duration = 100
    s.checkDuration()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(s.calls.length, count)
    s.duration = 103
    s.checkDuration()
    assert.equal(s.dashboardLines.length, 0)
    assert.equal(s.calls.length, count)
    now = at + 60000
    s.refresh()
    assert.match(s.request.url, /cloudsearch/)
}

test('a completed miss with suspended plain text keeps its retry deadline across toggles', () => {
    checkMissCooldown([103, 103, 103])
})

test('sub-millisecond duration jitter does not restart a completed miss with suspended text', () => {
    checkMissCooldown([103.0001, 103.0002, 103.0003])
})

test('a first plain result survives a duration refresh while Kuwo is still pending', () => {
    const s = fixture()
    let scheduled = false
    s.lookup = { restart() { scheduled = true }, stop() { scheduled = false } }
    s.refresh()
    s.searchLrclib()
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 97, plainLyrics: 'example' }])
    const pending = s.request
    assert.match(pending.url, /search.kuwo.cn/)
    assert.equal(s.dashboardLines[0]?.text, 'example')
    s.duration = 103
    s.checkDuration()
    assert.equal(pending.aborted, true)
    assert.equal(s.dashboardLines.length, 0)
    assert.equal(s.cache.get(s.trackKey)?.at, undefined)
    assert.equal(scheduled, true)
    s.duration = 100
    s.checkDuration()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(s.plainRecording.duration, 97)
    assert.equal(scheduled, true)
    s.startOnline()
    finishWithMisses(s, 503)
    assert.equal(s.cache.get(s.trackKey).plain, 'example')
    s.refresh()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(scheduled, false)
})

function pendingPlainReplacement() {
    const s = fixture()
    s.lookup.restart = () => s.startOnline()
    s.searchLrclib()
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 97, plainLyrics: 'first' }])
    s.reply('search.kuwo.cn', null)
    s.duration = 103
    s.refresh()
    for (let i = 0; i < 15 && s.request && !s.request.url.includes('lrclib.net'); i++)
        s.request.reply(null, 404)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 106, plainLyrics: 'second' }])
    assert.match(s.request.url, /search.kuwo.cn/)
    assert.equal(s.dashboardLines[0]?.text, 'second')
    return s
}

test('a replacement plain result cannot inherit the completed lookup time while Kuwo is pending', () => {
    const s = pendingPlainReplacement()
    s.duration = 100
    s.checkDuration()
    assert.equal(s.dashboardLines.length, 0)
    assert.match(s.request?.url || '', /cloudsearch/)
    const retry = s.request
    s.duration = 103
    s.checkDuration()
    assert.equal(s.dashboardLines[0]?.text, 'second')
    assert.equal(s.request, retry)
    finishWithMisses(s)
    s.refresh()
    assert.equal(s.request, null)
    assert.equal(s.dashboardLines[0]?.text, 'second')
})

test('a pending LRCLIB replacement survives a reload outside the previous lookup window', () => {
    const s = pendingPlainReplacement()
    const pending = s.request
    s.duration = 106
    s.checkDuration()
    assert.equal(s.dashboardLines[0]?.text, 'second')
    s.enabled = false
    s.scheduleRefresh()
    assert.equal(pending.aborted, true)
    s.enabled = true
    s.scheduleRefresh()
    assert.equal(s.dashboardLines[0]?.text, 'second')
    assert.equal(s.plainRecording.duration, 106)
    assert.match(s.request?.url || '', /cloudsearch/)
    finishWithMisses(s, 503)
    assert.equal(s.cache.get(s.trackKey).plain, 'second')
    s.refresh()
    assert.equal(s.dashboardLines[0]?.text, 'second')
    assert.equal(s.request, null)
})

function upgradePlainLyrics(duration = 100) {
    let now = 0
    const s = fixture({ preferredSource: 'amll', Date: { now: () => now } })
    s.searchLrclib()
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration, plainLyrics: 'example' }])
    s.reply('search.kuwo.cn', null)
    now = 61000
    s.refresh()
    assert.equal(s.dashboardLines[0].text, 'example')
    s.startOnline()
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    s.reply('qqMusicId=m21', partialTtml)
    assert.equal(s.dashboardLines.length, 2)
    assert.equal(s.plainLyrics, '')
    return s
}

test('rejecting a timed upgrade restores the plain lyrics on the dashboard and in the cache', () => {
    const s = upgradePlainLyrics()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    assert.equal(s.lookupPending, false)
    assert.equal(s.dashboardLines[0]?.text, 'example')
    finishWithMisses(s, 503)
    const cached = s.cache.get(s.trackKey)
    assert.equal(cached.plain, 'example')
    assert.equal(cached.plainRecording.duration, 100)
    assert.equal(cached.selected, null)
    s.refresh()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(s.dashboardLines[0].time, -1)
})

test('plain lyrics survive caching and reloading a timed upgrade before it is rejected', () => {
    const s = upgradePlainLyrics()
    finishWithMisses(s)
    const original = s.trackKey
    s.trackKey = 'another track'
    s.refresh()
    s.finish()
    assert.equal(s.cache.get(s.trackKey).plain, '')
    s.trackKey = original
    s.refresh()
    assert.equal(s.dashboardLines.length, 2)
    assert.equal(s.plainLyrics, '')
    s.linkRecordings(['qqMusicId:m21'], QQ.normalize({ ...qqSong, interval: 130 }))
    assert.equal(s.dashboardLines[0]?.text, 'example')
})

function rejectUpgradeAtLongerDuration() {
    const s = upgradePlainLyrics(97)
    s.duration = 103
    s.checkDuration()
    assert.equal(s.dashboardLines.length, 2)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    assert.equal(s.dashboardLines.length, 0)
    assert.equal(s.lookupPending, true)
    return s
}

test('rejecting a timed upgrade rechecks the plain recording at the current duration', () => {
    const s = rejectUpgradeAtLongerDuration()
    finishWithMisses(s, 503)
    assert.equal(s.cache.get(s.trackKey).plain, '')
})

for (const when of ['during lookup', 'after lookup', 'after reload']) {
    test('plain lyrics recover ' + when + ' when the player returns to a matching duration', () => {
        const s = rejectUpgradeAtLongerDuration()
        if (when !== 'during lookup') {
            finishWithMisses(s, 503)
            assert.equal(s.cache.get(s.trackKey).plain, '')
            if (when === 'after reload')
                s.refresh()
        }
        assert.equal(s.dashboardLines.length, 0)
        const pending = s.request
        s.duration = 100
        s.checkDuration()
        assert.equal(s.request, pending)
        assert.equal(s.dashboardLines[0]?.text, 'example')
        assert.equal(s.lookupPending, false)
        finishWithMisses(s, 503)
        assert.equal(s.cache.get(s.trackKey).plain, 'example')
        s.refresh()
        assert.equal(s.dashboardLines[0]?.text, 'example')
        assert.equal(s.plainRecording.duration, 97)
    })
}

test('a newer LRCLIB result replaces suspended plain text', () => {
    const s = rejectUpgradeAtLongerDuration()
    while (s.request && !s.request.url.includes('lrclib.net'))
        s.request.reply(null, 404)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 103, plainLyrics: 'new' }])
    finishWithMisses(s)
    s.duration = 100
    s.checkDuration()
    s.refresh()
    assert.equal(s.dashboardLines[0]?.text, 'new')
    assert.equal(s.plainRecording.duration, 103)
})

function instrumentalAfterPlain(dt) {
    let now = 0
    const s = fixture({ Date: { now: () => now } })
    s.lookup.restart = () => s.startOnline()
    s.searchLrclib()
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, plainLyrics: 'example' }])
    s.reply('search.kuwo.cn', null)
    now += 61000
    s.refresh()
    assert.equal(s.dashboardLines[0].text, 'example')
    s.reply('cloudsearch', search(ncm(10, dt)))
    s.reply('v1?id=10', { pureMusic: true })
    return s
}

test('a trusted instrumental verdict hides plain lyrics immediately and on reload until it expires', () => {
    const s = instrumentalAfterPlain(100000)
    assert.equal(s.dashboardLines.length, 0)
    assert.equal(s.cache.get(s.trackKey).plain, '')
    assert.equal(s.request, null)
    const count = s.calls.length
    s.refresh()
    assert.equal(s.dashboardLines.length, 0)
    assert.ok(s.pureRecordings)
    assert.equal(s.calls.length, count)
    s.cache.get(s.trackKey).at -= 61000
    s.refresh()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.match(s.request.url, /cloudsearch/)
})

test('plain lyrics return when a duration correction invalidates the instrumental verdict', () => {
    const s = instrumentalAfterPlain(97000)
    s.refresh()
    assert.equal(s.dashboardLines.length, 0)
    s.scheduleRefresh = () => s.refresh()
    s.duration = 104
    s.checkDuration()
    assert.equal(s.pureRecordings, null)
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(s.cache.get(s.trackKey).plain, 'example')
})

test('a fresh instrumental verdict hides plain lyrics again when the duration recovers', () => {
    const s = instrumentalAfterPlain(97000)
    const cached = s.cache.get(s.trackKey)
    const at = cached.at
    const count = s.calls.length
    s.duration = 104
    s.checkDuration()
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(cached.plain, 'example')
    s.duration = 100
    s.checkDuration()
    assert.ok(s.pureRecordings)
    assert.equal(s.dashboardLines.length, 0)
    assert.equal(s.plainRecording, null)
    assert.equal(cached.plain, '')
    assert.equal(cached.plainRecording, null)
    assert.equal(cached.at, at)
    assert.equal(s.calls.length, count)
    cached.at -= 60000
    s.duration = 101
    s.checkDuration()
    assert.equal(s.pureRecordings, null)
    assert.equal(s.dashboardLines[0]?.text, 'example')
    assert.equal(cached.plain, 'example')
    assert.match(s.request.url, /cloudsearch/)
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

test('a late LX excerpt cannot hide a longer fallback or stop online lookup', () => {
    const options = { duration: 200, target: { ...target, duration: 200 } }
    const fallback = { lyric: Array.from({ length: 23 }, (_, i) => {
        const at = 5 * (i + 1)
        return `[0${Math.floor(at / 60)}:${String(at % 60).padStart(2, '0')}]甲乙`
    }).join('\n') }
    for (const end of ['02:40', '03:15']) {
        const excerpt = { lyric: words.replace('00:01', '02:30').replace('01:20', end) }
        for (const candidates of [[fallback, excerpt], [excerpt, fallback]]) {
            const s = fixture(options)
            s.resolveCache({ candidates })
            assert.equal(s.lines.length, 23)
            assert.equal(s.selected.complete, false)
            assert.ok(s.request.url.includes('cloudsearch'))
        }
        const solo = fixture(options)
        solo.resolveCache(excerpt)
        assert.equal(solo.selected.complete, true)
        assert.equal(solo.request, null)
    }
})

test('a single long line cannot block a full track when text length and span disagree', () => {
    const row = { lyric: '[00:01]甲乙丙丁戊己庚辛壬癸' }
    const full = { lyric: words }
    for (const candidates of [[row, full], [full, row]]) {
        const s = fixture()
        s.resolveCache({ candidates })
        assert.equal(s.selected.complete, true)
        assert.equal(s.lines.length, 2)
    }
})

test('a confident excerpt cannot end lookup before a full match replaces tentative QQ lyrics', () => {
    const s = fixture({ preferredSource: 'qq' })
    const times = Array.from({ length: 18 }, (_, i) => 5 * (i + 1))
    const fallback = times.map(at =>
        `[0${Math.floor(at / 60)}:${String(at % 60).padStart(2, '0')}]甲乙`).join('\n')
    const timed = at => `[${at},550](${at},250,0)甲(${at + 250},300,0)乙`
    s.startOnline()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 104 }))
    s.replyRpc('GetPlayLyricInfo', null)
    s.reply('songmid=m21', { lyric: fallback })
    assert.equal(s.lines.length, 18)
    assert.equal(s.selected.confident, false)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', null)
    s.reply('cloudsearch', search(ncm(10), ncm(11)))
    s.reply('v1?id=10', { yrc: { lyric: [75000, 80000].map(timed).join('\n') } })
    assert.equal(s.lines.length, 18)
    assert.equal(s.selected.complete, false)
    s.reply('ncmMusicId=10', null)
    s.reply('v1?id=11', { yrc: { lyric: times.map(at => timed(at * 1000)).join('\n') } })
    assert.equal(s.lines.length, 18)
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
    s.reply('krcs.kugou.com/search', null, 429)
    assert.equal(s.request, null)
    assert.equal(s.lines.length, 2)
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

test('NetEase translations and romanization follow the selected main track and fall back independently', () => {
    const s = fixture()
    const body = {
        lrc: { lyric: line },
        yrc: { lyric: yrc.split('\n')[0] },
        tlyric: { lyric: '[00:01]regular translation' },
        romalrc: { lyric: '[00:01]regular reading' },
        ytlrc: { lyric: '[1500,400](1500,400,0)timed translation' },
        yromalrc: { lyric: '[00:01.50]timed reading' }
    }
    const regular = s.neteaseTracks(body)
    assert.equal(s.wordTimed(regular.lines), false)
    assert.equal(regular.translation[0].words, 'regular translation')
    assert.equal(regular.romanization[0].words, 'regular reading')

    const partial = s.neteaseTracks({ ...body, tlyric: { lyric: '[00:01]' } })
    assert.equal(partial.translation[0].words, 'timed translation')
    assert.equal(partial.romanization[0].words, 'regular reading')
    assert.equal(s.neteaseTracks({ ...body, romalrc: null }).romanization[0].words, 'timed reading')

    const full = { ...body, yrc: { lyric: yrc } }
    const timed = s.neteaseTracks(full)
    assert.equal(s.wordTimed(timed.lines), true)
    assert.equal(timed.translation[0].words, 'timed translation')
    assert.equal(timed.romanization[0].words, 'timed reading')
    const fallback = s.neteaseTracks({ ...full, yromalrc: { lyric: 'invalid' } })
    assert.equal(fallback.translation[0].words, 'timed translation')
    assert.equal(fallback.romanization[0].words, 'regular reading')
})

test('a NetEase translation-only instrumental flag applies only when both main tracks are unusable', () => {
    const s = fixture()
    for (const field of ['ytlrc', 'tlyric']) {
        const flag = { [field]: { pureMusic: true } }
        assert.equal(s.neteaseTracks({ ...flag, lrc: { lyric: line } }).lines.length, 2)
        assert.equal(s.neteaseTracks({ ...flag, yrc: { lyric: yrc } }).lines.length, 2)
        assert.equal(s.neteaseTracks(flag).pure, true)
    }
    assert.equal(s.neteaseTracks({ lrc: { lyric: '' } }), null)
})

test('whole-line YRC retains its end times when LRC is equally complete', () => {
    const s = fixture()
    const timed = '[1000,400](1000,400,0)甲乙\n[80000,500](80000,500,0)丙丁'
    const track = s.neteaseTracks({ yrc: { lyric: timed }, lrc: { lyric: line } })
    assert.equal(s.offer(track), false)
    assert.equal(s.displayLines[0].estimated, true)
    assert.equal(s.displayLines[0].units.at(-1).end, .4)
})

function checkNativeTrack(s) {
    assert.equal(s.request, null)
    assert.equal(s.selected.complete, true)
    assert.equal(s.displayLines[0].estimated, false)
    assert.equal(s.displayLines[0].units[1].start, .4)
    assert.equal(s.displayLines[1].units[1].start, .25)
    assert.equal(s.translationLines[0].words, '一二')
    assert.equal(s.romanizationLines[0].words, 'jia yi')
    const cached = s.cache.get('key')
    s.refresh()
    assert.equal(s.lines, cached.lines)
    assert.equal(s.translationLines, cached.translation)
    assert.equal(s.romanizationLines, cached.romanization)
}

const sample = name => fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8').trim()

test('QQ first can finish with the packed QRC before contacting another service', () => {
    const s = fixture({ preferredSource: 'qq' })
    s.startOnline()
    s.replyRpc('DoSearchForQQMusicLite', qq)
    s.replyRpc('GetPlayLyricInfo', rpc({
        lyric: sample('lyrics.qrc.hex'), trans: '[00:01]一二', roma: '[00:01]jia yi'
    }))
    checkNativeTrack(s)
    assert.equal(s.calls.length, 2)
})

test('a preferred provider runs once, with NetEase still available after a QQ miss', () => {
    for (const preferredSource of ['qq', 'amll', 'kugou', 'unknown']) {
        const s = fixture({ preferredSource })
        s.startOnline()
        if (preferredSource === 'amll')
            s.reply('lyrics/search', null)
        if (preferredSource === 'kugou')
            s.reply('man=yes', null, 403)
        s.reply('musicu.fcg', null, 429)
        s.reply('cloudsearch', null, 429)
        if (preferredSource !== 'amll')
            s.reply('lyrics/search', null)
        if (preferredSource !== 'kugou')
            s.reply('man=yes', null, 403)
        assert.match(s.request.url, /lrclib\.net/)
    }
})

test('QQ requests QRC for the numeric ID, resolving only missing IDs from the mid', () => {
    for (const song of [qqSong, { ...qqSong, mid: undefined }, { ...qqSong, id: undefined }]) {
        const s = fixture()
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(song))
        if (!song.id) {
            const detail = s.replyRpc('get_song_detail_yqq', rpc({ track_info: qqSong }))
            assert.equal(detail.song_mid, 'm21')
        }
        const param = s.replyRpc('GetPlayLyricInfo', rpc({
            lyric: qrc, trans: '[00:01]一二', roma: '[00:01]jia yi'
        }))
        assert.equal(param.songID, 21)
        assert.equal(Qt.atob(param.songName), 'Sample')
        assert.equal(Qt.atob(param.singerName), 'Lyra')
        assert.equal(param.interval, 100)
        assert.deepEqual([param.qrc, param.trans, param.roma], [1, 1, 1])
        checkNativeTrack(s)
    }
})

test('sparse QQ details keep search credits for the same mid', () => {
    const s = fixture()
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { id: 21, mid: 'm21' } }))
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(Qt.atob(params.singerName), 'Lyra')
    assert.equal(s.selected.complete, true)
})

test('verified QQ details can complete a duet even when the search omitted a singer', () => {
    for (const cached of [true, false]) {
        const s = fixture({ target: { ...target, artists: ['Lyra', 'Vega'] } })
        if (cached)
            s.offer({ lines: s.parseLrc(line) })
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined, interval: undefined }))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
        s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
        assert.equal(s.selected.complete, true)
        assert.equal(s.request, null)
    }
})

function interruptedDuet({ album = '', lx = true } = {}) {
    const s = fixture({ target: { ...target, album, artists: ['Lyra', 'Vega'] }, preferredSource: 'qq' })
    const local = lx ? { lyric: line } : null
    s.resolveCache(local)
    s.replyRpc('DoSearchForQQMusicLite', null)
    s.reply('smartbox', { data: { song: { itemlist: [{ mid: 'm21', name: 'Sample', singer: 'Lyra' }] } } })
    const pending = s.request
    if (album)
        assert.match(pending.url, /cloudsearch/)
    else
        assert.equal(JSON.parse(pending.body).request.method, 'get_song_detail_yqq')
    s.trackKey = 'other'
    s.refresh()
    assert.equal(pending.aborted, true)
    s.trackKey = 'key'
    s.refresh()
    s.resolveCache(local)
    if (!lx)
        s.resolveCache(null) // LX can still be empty on the delayed retry.
    pending.reply(rpc({ track_info: { ...duet, interval: 130 } }))
    return s
}

test('verified QQ detail completes earlier smartbox credits after an interrupted duet lookup', () => {
    const s = interruptedDuet()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(params.songID, 21)
    assert.equal(Qt.atob(params.singerName), 'Lyra, Vega')
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('a confident QQ hit with both IDs can verify missing smartbox credits after interruption', () => {
    const s = interruptedDuet()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
    const detail = s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
    assert.equal(detail.song_mid, 'm21')
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(params.songID, 21)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('QQ can verify a smartbox duet below the score cutoff when the player supplies an album', () => {
    const s = interruptedDuet({ album: 'Studio' })
    const full = { ...duet, album: { name: 'Studio' } }
    const sparse = s.recordingsById.get('qqMusicId:m21').recordings[0]
    assert.equal(Match.eligible(s.target, sparse), null)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(full))
    assert.equal(s.selected.marks, 0)
    assert.deepEqual(Array.from(sparse.artists), ['Lyra'])
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: full }))
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(s.selected.marks, 2)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('QQ verifies both IDs without LX and ends the search on confirmed duet QRC', () => {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
    assert.equal(s.lines.length, 0)
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(params.songID, 21)
    assert.equal(s.selected.marks, 2)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

test('an unavailable QQ detail leaves eligible duet QRC as a tentative fallback without LX', () => {
    for (const [status, info] of [[200, null], [503, null], [200, { mid: 'm21', id: 21 }],
        [200, { mid: 'm21' }], [200, { id: 21 }], [200, {}]]) {
        const s = interruptedDuet({ lx: false })
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        s.replyRpc('get_song_detail_yqq', info ? rpc({ track_info: info }) : null, status)
        s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
        assert.deepEqual(Array.from(s.recordingsById.get('qqMusicId:m21').recordings[0].artists), ['Lyra'])
        assert.equal(s.selected.marks, 2)
        assert.equal(s.selected.confident, false)
        assert.equal(s.selected.complete, false)
        s.reply('songmid=m21', null)
        s.reply('qqMusicId=m21', null)
        s.reply('qqMusicId=21', null)
        assert.match(s.request.url, /cloudsearch/)
    }
})

test('a failed QQ verification cannot rescue an ineligible hit or replace LX lines', () => {
    for (const options of [{ album: 'Studio', lx: false }, { album: 'Studio' }, {}]) {
        const s = interruptedDuet(options)
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...duet, album: options.album }))
        s.replyRpc('get_song_detail_yqq', null, 503)
        assert.match(s.request.url, /cloudsearch/)
        assert.equal(s.lines.length, options.lx === false ? 0 : 2)
        assert.deepEqual(Array.from(s.recordingsById.get('qqMusicId:m21').recordings[0].artists), ['Lyra'])
    }
})

test('without LX a conflicting QQ detail still rules out the duet lookup', () => {
    for (const changed of [{ id: 22 }, { mid: 'm22' }, { title: 'Sample (Live)' },
        { singer: ['Another'] }, { interval: 130 }, { singer: undefined, interval: 130 },
        { singer: undefined, id: 22 }, { mid: undefined, title: 'Sample (Live)' },
        { mid: undefined, id: undefined, title: 'Sample (Live)' }]) {
        const s = interruptedDuet({ lx: false })
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, ...changed } }))
        assert.match(s.request.url, /cloudsearch/)
        assert.equal(s.lines.length, 0)
    }
})

function checkRejectedQQDetail(changed, id) {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, ...changed } }))
    s.reply('cloudsearch', null)
    const item = { musicNames: ['Sample'], artistNames: ['Lyra', 'Vega'], qqMusicIds: [id] }
    s.reply('lyrics/search', { data: { items: [item] } })
    if (s.request?.url.includes('lyrics/get'))
        s.reply('lyrics/get', ttml)
    else
        s.reply('lyrics/search', null)
    for (const part of ['man=yes', 'songsearch.kugou.com'])
        s.reply(part, null, 404)
    if (!s.lines.length) {
        s.reply('lrclib.net', null, 404)
        s.reply('search.kuwo.cn', null, 404)
    }
    assert.equal(s.request, null)
    assert.equal(s.displayLines.length, 0)
    assert.equal(s.cache.get(s.trackKey).lines.length, 0)
    assert.equal(s.calls.some(call => call.url.includes('lyrics/get')), false)
}

for (const [missing, id] of [['mid', 'm21'], ['id', 21]]) {
    test(`QQ detail without singers still blocks a conflicting recording via AMLL ID ${id}`, () => {
        checkRejectedQQDetail({ singer: undefined, interval: 130 }, id)
    })

    test(`single-ID QQ detail blocks duration and edition conflicts via the omitted AMLL ID ${id}`, () => {
        checkRejectedQQDetail({ [missing]: undefined, interval: 130 }, id)
        checkRejectedQQDetail({ [missing]: undefined, singer: undefined, title: 'Sample (Live)' }, id)
    })

    test(`QQ detail without ${missing} can keep a tentative duet QRC without completing credits`, () => {
        checkTentativeDuetQrc({ [missing]: undefined })
    })

    test(`QQ detail without ${missing} can use the search title alias to fetch tentative QRC`, () => {
        checkTentativeDuetQrc({ ...duet, title: '样本', [missing]: undefined }, bilingualDuet)
    })

    test(`QQ detail without ${missing} or a repeated title alias preserves cached QRC`, () => {
        let now = 0
        const s = fixture({ target: { ...target, artists: ['Lyra', 'Vega'] }, preferredSource: 'qq',
            Date: { now: () => now } })
        s.resolveCache(null)
        s.replyRpc('DoSearchForQQMusicLite', qq)
        s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
        for (const part of ['songmid=m21', 'qqMusicId=m21', 'qqMusicId=21', 'cloudsearch', 'lyrics/search',
            'man=yes', 'songsearch.kugou.com'])
            s.reply(part, null, 404)
        const rows = s.cache.get(s.trackKey).lines
        assert.equal(rows.length, 2)
        now = 61000
        s.refresh()
        s.resolveCache(null)
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingualDuet))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, title: '样本', [missing]: undefined } }))
        assert.equal(s.displayLines.length, 2)
        for (const part of ['cloudsearch', 'lyrics/search', 'man=yes', 'songsearch.kugou.com'])
            s.reply(part, null, 404)
        assert.equal(s.request, null)
        assert.equal(s.selected.confident, false)
        assert.equal(s.cache.get(s.trackKey).lines, rows)
        assert.equal(s.cache.get(s.trackKey).selected.marks, 2)
    })
}

test('a verified QQ pair can confirm a duet using the matching search title alias', () => {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingualDuet))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, title: '样本' } }))
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(params.songID, 21)
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

for (const [reason, reply, status] of [
    ['HTTP 503', null, 503],
    ['a null result', null, 200],
    ['empty track info', rpc({ track_info: {} }), 200],
    ['a matching title without IDs', rpc({ track_info: { title: '样本' } }), 200]
]) {
    test(`QQ keeps the search title alias for tentative QRC after ${reason}`, () => {
        const s = interruptedDuet({ lx: false })
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingualDuet))
        s.replyRpc('get_song_detail_yqq', reply, status)
        assertTentativeDuetQrc(s)
        assert.equal(s.displayLines.length, 2)
        assert.equal(s.cache.get(s.trackKey).lines.length, 2)
    })
}

test('a matching QQ search alias cannot bypass a detail cooldown', () => {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingualDuet))
    s.replyRpc('get_song_detail_yqq', null, 429)
    assert.equal(s.coolingDown('qq'), true)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', null)
    assert.match(s.request.url, /cloudsearch/)
})

test('a QQ search retry without a repeated title alias keeps lines and permits a later QRC upgrade', () => {
    let now = 0
    const s = fixture({ preferredSource: 'qq', Date: { now: () => now } })
    const hit = { ...qqSong, title: '样本' }
    const bilingual = { ...hit, name: 'Sample' }
    s.lookup.restart = () => s.startOnline()
    s.refresh()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingual))
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: line }))
    finishWithMisses(s)
    const rows = s.lines
    assert.equal(rows.length, 2)
    now += 61000
    s.refresh()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(hit))
    assert.equal(s.lines, rows)
    s.replyRpc('GetPlayLyricInfo', null, 404)
    finishWithMisses(s)
    assert.equal(s.cache.get(s.trackKey).lines, rows)
    now += 61000
    s.refresh()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingual))
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(s.selected.complete, true)
    assert.equal(s.request, null)
})

for (const order of ['on retry', 'later in the same response', 'first in the same response']) {
    test('QQ can supply a missing search alias ' + order, () => {
        let now = 0
        const s = fixture({ preferredSource: 'qq', Date: { now: () => now } })
        const hit = { ...qqSong, title: '样本' }
        const bilingual = { ...hit, name: 'Sample' }
        s.lookup.restart = () => s.startOnline()
        s.refresh()
        if (order === 'on retry') {
            s.replyRpc('DoSearchForQQMusicLite', qqSearch(hit))
            finishWithMisses(s)
            now += 61000
            s.refresh()
            s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingual))
        } else {
            s.replyRpc('DoSearchForQQMusicLite', order.startsWith('first')
                ? qqSearch(bilingual, hit) : qqSearch(hit, bilingual))
        }
        const param = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
        assert.equal(param.songID, 21)
        assert.equal(s.selected.complete, true)
        assert.equal(s.request, null)
        assert.equal(s.cache.get(s.trackKey).lines.length, 2)
    })
}

test('a later QQ alias cannot replace an earlier explicit alias or erase conflicting metadata', () => {
    const hit = { ...qqSong, title: '样本' }
    for (const change of [{ mid: undefined }, { id: undefined }, { mid: 'm22' }, { id: 22 },
        { title: '另一首歌' }, { title: '样本 (Live)' }, { name: 'Other' }, { interval: 130 }, { singer: 'Another' }]) {
        const s = fixture()
        s.qqCandidates(qqSearch({ ...hit, ...change }))
        s.qqCandidates(qqSearch({ ...hit, name: 'Sample' }))
        assert.equal(Match.confidence(s.target, s.recordingsById.get('qqMusicId:m21').recordings), null)
    }
})

test('QQ search aliases require both IDs and the full title and cannot override new evidence', () => {
    const hit = { ...qqSong, title: '样本' }
    for (const change of [{ mid: undefined }, { id: undefined }, { mid: 'm22' }, { id: 22 },
        { title: '另一首歌' }, { title: '样本 (Live)' }, { name: 'Other' }, { interval: 130 }, { singer: 'Another' }]) {
        const s = fixture()
        s.qqCandidates(qqSearch({ ...hit, name: 'Sample' }))
        assert.equal(s.qqCandidates(qqSearch({ ...hit, ...change })).length, 0)
        assert.equal(Match.confidence(s.target, s.recordingsById.get('qqMusicId:m21').recordings), null)
    }
})

test('QQ cannot borrow a search title alias over conflicting detail metadata', () => {
    for (const ids of [{ mid: 'm21' }, { id: 21 }, { mid: 'm21', id: 21 }, {}]) {
        const conflicts = [{ title: '另一首歌' }, { title: '样本 (Live)' }, { name: 'Other' },
            { interval: 130 }, { singer: 'Another' }]
        if (ids.mid || ids.id)
            conflicts.push({ mid: ids.mid && 'm22', id: ids.id && 22 })
        for (const changed of conflicts) {
            const s = interruptedDuet({ lx: false })
            s.replyRpc('DoSearchForQQMusicLite', qqSearch(bilingualDuet))
            const detail = { ...ids, title: '样本', singer: duet.singer, interval: 100, ...changed }
            s.replyRpc('get_song_detail_yqq', rpc({ track_info: detail }))
            assert.match(s.request.url, /cloudsearch/)
            assert.equal(s.lines.length, 0)
        }
    }
})

test('a contradictory QQ identifier cannot attach a duration conflict to the search pair', () => {
    for (const changed of [{ mid: 'm22' }, { id: 22 }, { mid: undefined, id: undefined }]) {
        const s = interruptedDuet({ lx: false })
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, ...changed, interval: 130 } }))
        assert.match(s.request.url, /cloudsearch/)
        const group = s.recordingsById.get('qqMusicId:m21')
        assert.equal(group, s.recordingsById.get('qqMusicId:21'))
        assert.equal(Match.confidence(s.target, group.recordings), false)
        assert.equal(s.recordingsById.size, 2)
    }
})

function checkTentativeDuetQrc(changed, hit = duet) {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(hit))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, singer: 'Lyra', ...changed } }))
    assertTentativeDuetQrc(s)
    return s
}

function assertTentativeDuetQrc(s) {
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(params.songID, 21)
    assert.equal(Qt.atob(params.singerName), 'Lyra, Vega')
    assert.deepEqual(Array.from(s.recordingsById.get('qqMusicId:m21').recordings[0].artists), ['Lyra'])
    s.reply('songmid=m21', { lyric: line })
    for (const part of ['qqMusicId=m21', 'qqMusicId=21', 'cloudsearch', 'lyrics/search', 'man=yes', 'songsearch.kugou.com'])
        s.reply(part, null, 404)
    assert.equal(s.request, null)
    assert.equal(s.selected.confident, false)
    assert.equal(s.selected.complete, false)
    assert.equal(s.selected.marks, 2)
    assert.equal(s.cache.get(s.trackKey).selected.marks, 2)
}

test('a QQ detail naming only the lead singer keeps the original duet QRC as a fallback', () => {
    checkTentativeDuetQrc({})
})

test('a later verified QQ pair can confirm cached QRC after either single-ID detail', () => {
    for (const missing of ['mid', 'id']) {
        const s = checkTentativeDuetQrc({ [missing]: undefined })
        s.cache.get(s.trackKey).at -= 60000
        s.refresh()
        s.resolveCache(null)
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        assert.equal(s.selected.confident, false)
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
        s.replyRpc('GetPlayLyricInfo', null, 503)
        assert.equal(s.request, null)
        assert.equal(s.selected.complete, true)
        assert.equal(s.cache.get(s.trackKey).selected.complete, true)
    }
})

test('a tentative QQ detail cannot add a numeric lyric lookup to a mid-only duet hit', () => {
    const s = interruptedDuet({ lx: false })
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...duet, id: undefined }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, singer: 'Lyra' } }))
    s.reply('songmid=m21', { lyric: line })
    assert.equal(s.selected.confident, false)
    assert.deepEqual(Array.from(s.selected.sourceIds), ['qqMusicId:m21'])
})

test('both QQ IDs and explicit verified credits must match before filling a sparse hit', () => {
    for (const changed of [{ mid: 'm22' }, { id: 22 }, { id: undefined }, { mid: undefined }, { singer: undefined },
        { singer: ['Lyra'] }, { singer: ['Lyra', 'Nova'] }, { interval: 104 }]) {
        const s = interruptedDuet()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, ...changed } }))
        assert.match(s.request.url, /cloudsearch/)
        assert.equal(s.selected.marks, 0)
        assert.deepEqual(Array.from(s.recordingsById.get('qqMusicId:m21').recordings[0].artists), ['Lyra'])
    }
})

test('a full QQ hit skips credit verification if another recording check would still fail', () => {
    for (const changed of [{ interval: 104 }, { title: 'Sample (Live)' }, { singer: 'Another' },
        { id: 22 }, { mid: 'other' }]) {
        const s = interruptedDuet()
        s.qqCandidates(qqSearch({ ...qqSong, id: undefined, ...changed }))
        if (changed.mid)
            s.linkRecordings(['qqMusicId:m21', 'qqMusicId:other'])
        s.replyRpc('DoSearchForQQMusicLite', qqSearch(duet))
        assert.match(s.request.url, /cloudsearch/)
        assert.equal(s.selected.marks, 0)
    }
})

test('QQ detail completes sparse singer credits using CV aliases in either order', () => {
    for (const singer of [['角色（CV：Lyra）', 'Vega'], ['Vega', '角色（CV：Lyra）']]) {
        const s = fixture({ target: { ...target, artists: ['Lyra', 'Vega'] }, preferredSource: 'qq' })
        s.resolveCache({ lyric: line })
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, singer } }))
        const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
        assert.equal(params.songID, 21)
        assert.equal(s.selected.complete, true)
        assert.equal(s.request, null)
    }
})

test('QQ can fill a missing duet credit after a smartbox hit without duration', () => {
    const s = interruptedDuet()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
    const singer = ['角色（CV：Lyra）', 'Vega']
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, singer } }))
    const params = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(Qt.atob(params.singerName), singer.join(', '))
    assert.equal(s.selected.complete, true)
})

test('QQ smartbox keeps both lyric endpoints when both detail singers use CV aliases', () => {
    const aliases = ['角色一（CV：Lyra）', '角色二（CV：Vega）']
    for (const singer of [aliases, aliases.slice().reverse()]) {
        const s = fixture({ target: { ...target, artists: ['Lyra', 'Vega'] }, preferredSource: 'qq' })
        s.startOnline()
        s.replyRpc('DoSearchForQQMusicLite', null)
        s.reply('smartbox', { data: { song: { itemlist: [{ mid: 'm21', name: 'Sample', singer: 'Lyra' }] } } })
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...duet, singer } }))
        const params = s.replyRpc('GetPlayLyricInfo', null)
        assert.equal(params.songID, 21)
        assert.equal(Qt.atob(params.singerName), singer.join(', '))
        s.reply('songmid=m21', { lyric: words })
        assert.equal(s.selected.complete, true)
        assert.equal(s.lines.length, 2)
        assert.equal(s.request, null)
    }
})

test('QQ detail cannot complete two earlier credits with a single CV alias', () => {
    const s = fixture({ target: { ...target, artists: ['Lyra', 'Vega', 'Nova'] } })
    const hit = { ...qqSong, id: undefined, singer: ['Lyra', '角色'] }
    s.qqCandidates(qqSearch(hit))
    s.completeQQCredits({ ...s.target, mid: 'm21', id: '21', artists: ['角色（CV：Lyra）', 'Vega', 'Nova'] })
    const [earlier] = s.recordingsById.get('qqMusicId:m21').recordings
    assert.deepEqual(Array.from(earlier.artists), hit.singer)
})

test('QQ detail cannot complete earlier credits using singers inherited from search', () => {
    const s = interruptedDuet()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...duet, id: undefined }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { mid: 'm21', id: 21 } }))
    assert.match(s.request.url, /cloudsearch/)
    assert.equal(s.selected.marks, 0)
})

test('QQ detail cannot overwrite the duration of the current search hit', () => {
    const s = fixture({ remainingSources: ['netease'] })
    const rows = s.parseLrc(line)
    s.offer({ lines: rows })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined, interval: 104 }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: qqSong }))
    assert.match(s.request.url, /cloudsearch/)
    assert.equal(s.lines, rows)
})

test('QQ detail preserves conflicting evidence and sparse credits on other linked IDs', () => {
    for (const changed of [{ interval: 104 }, { title: 'Sample (Live)' }, { singer: 'Another' },
        { id: 22 }, { mid: 'other' }]) {
        const s = interruptedDuet()
        const earlier = { ...qqSong, id: undefined, ...changed }
        s.qqCandidates(qqSearch(earlier))
        if (changed.mid)
            s.linkRecordings(['qqMusicId:m21', 'qqMusicId:other'])
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
        if (s.request?.body)
            s.replyRpc('get_song_detail_yqq', rpc({ track_info: duet }))
        assert.match(s.request.url, /cloudsearch/)
        assert.equal(s.selected.marks, 0)
    }
})

test('QQ can still use the original mid when the detail service has no matching record', () => {
    for (const track_info of [null, { ...qqSong, mid: 'm22' }]) {
        const s = fixture({ remainingSources: ['amll', 'kugou'] })
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', null)
        s.reply('smartbox', { data: { song: { itemlist: [{ ...qqSong, id: undefined }] } } })
        s.replyRpc('get_song_detail_yqq', rpc({ track_info }))
        s.reply('songmid=m21', { lyric: Qt.btoa(line) })
        assert.equal(s.lines[0].words, '甲乙')
        s.reply('qqMusicId=m21', null)
        assert.ok(s.request.url.includes('lyrics/search'))
    }
})

test('same-mid QQ details can lower confidence before legacy and AMLL fallbacks', () => {
    for (const trusted of [true, false]) {
        const s = fixture({ remainingSources: ['amll', 'kugou'] })
        const rows = s.parseLrc(line)
        if (trusted)
            s.offer({ lines: rows })
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined, interval: undefined }))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, interval: 104 } }))
        if (trusted) {
            assert.equal(s.lines, rows)
        } else {
            s.reply('songmid=m21', null)
            s.reply('qqMusicId=m21', ttml)
            assert.equal(s.selected.confident, false)
            assert.equal(s.selected.complete, false)
        }
        assert.ok(s.request.url.includes('lyrics/search'))
    }
})

test('QQ drops a mid when its own detail confirms a different recording', () => {
    for (const changed of [{ title: 'Sample (Live)' }, { singer: 'Another' }, { interval: 130 }]) {
        const s = fixture({ remainingSources: ['amll', 'kugou'] })
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }))
        s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, ...changed } }))
        assert.ok(s.request.url.includes('lyrics/search'))
        assert.equal(s.lines.length, 0)
    }
})

const sparseQQ = qqSearch({ ...qqSong, id: undefined, interval: undefined })
const upload = { musicNames: ['Sample'], artistNames: ['Lyra'] }

function afterQQDetail(interval) {
    const s = fixture({ preferredSource: 'qq' })
    const rows = s.parseLrc(line)
    s.offer({ lines: rows })
    s.startOnline()
    s.replyRpc('DoSearchForQQMusicLite', sparseQQ)
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, interval } }))
    s.reply('cloudsearch', null)
    assert.equal(s.lines, rows)
    return s
}

test('AMLL search cannot upgrade trusted lyrics using any ID of a rejected or tentative QQ upload', () => {
    for (const interval of [130, 104]) {
        for (const ids of [{ qqMusicIds: ['m21'] }, { qqMusicIds: [21] },
            { ncmMusicIds: [10], qqMusicIds: [21, 'm21'] }]) {
            const s = afterQQDetail(interval)
            const rows = s.lines
            s.reply('lyrics/search', { data: { items: [{ ...upload, ...ids }] } })
            if (s.request?.url.includes('lyrics/get'))
                s.reply('lyrics/get', ttml)
            assert.equal(s.lines, rows)
            s.reply('lyrics/search', { data: { items: [{ ...upload, ...ids }, { ...upload, qqMusicIds: ['m22'] }] } })
            s.reply('qqMusicId=m22', ttml)
            assert.equal(s.selected.complete, true)
        }
    }
})

test('overlapping AMLL uploads share recording checks in either order', () => {
    const first = { ...upload, ncmMusicIds: [10] }
    const linked = { ...first, qqMusicIds: ['m21'] }
    for (const items of [[first, linked], [linked, first]]) {
        const s = afterQQDetail(130)
        const rows = s.lines
        s.reply('lyrics/search', { data: { items } })
        if (s.request?.url.includes('lyrics/get'))
            s.reply('ncmMusicId=10', ttml)
        assert.equal(s.lines, rows)
        s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m22'] }] } })
        s.reply('qqMusicId=m22', ttml)
        assert.equal(s.selected.complete, true)
    }
})

test('a new recording conflict reaches a QQ mid linked earlier by numeric ID', () => {
    const s = fixture({ preferredSource: 'qq' })
    const rows = s.parseLrc(line)
    s.offer({ lines: rows })
    s.startOnline()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: 22, mid: 'm22' }, qqSong))
    s.replyRpc('GetPlayLyricInfo', null, 429)
    s.reply('qqMusicId=m22', null, 404)
    s.reply('qqMusicId=22', null, 404)
    s.reply('cloudsearch', search(ncm(10, 130000)))
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10], qqMusicIds: [21] }] } })
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    if (s.request?.url.includes('lyrics/get'))
        s.reply('qqMusicId=m21', ttml)
    assert.equal(s.lines, rows)
    assert.match(s.request.url, /krcs\.kugou/)
})

test('QQ metadata revalidates already displayed AMLL lines before fallback selection', () => {
    for (const interval of [130, 104]) {
        const s = fixture({ preferredSource: 'amll' })
        s.startOnline()
        s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
        s.reply('qqMusicId=m21', { status: 200, data: { lyrics:
            '<tt><body><p begin="1s">甲乙</p><p begin="80s">丙丁</p></body></tt>' } })
        assert.equal(s.lines.length, 2)
        assert.equal(s.selected.confident, true)
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval }))
        if (interval === 130) {
            assert.equal(s.lines.length, 0)
            assert.equal(s.selected, null)
        } else {
            assert.equal(s.lines.length, 2)
            assert.equal(s.selected.confident, false)
        }
        s.reply('smartbox', null)
        s.reply('cloudsearch', null)
        s.reply('man=yes', null, 429)
        if (interval === 130)
            s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, syncedLyrics: words }])
        assert.equal(s.cache.get(s.trackKey).selected.complete, interval === 130)
    }
})

test('a rejected or tentative AMLL upgrade restores the independent LX tracks', () => {
    for (const interval of [130, 104]) {
        const s = fixture({ preferredSource: 'amll' })
        s.resolveCache({ lyric: line, translation: '[00:01]一二', romanization: '[00:01]jia yi' })
        const rows = s.lines
        s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
        s.reply('qqMusicId=m21', partialTtml)
        assert.equal(s.selected.coverage, .5)
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval }))
        assert.equal(s.lines, rows)
        assert.equal(s.selected.confident, true)
        assert.equal(s.translationLines[0].words, '一二')
        assert.equal(s.romanizationLines[0].words, 'jia yi')
        s.reply('smartbox', null)
        s.reply('cloudsearch', null)
        s.reply('man=yes', null, 429)
        s.refresh()
        assert.equal(s.lines, rows)
        assert.equal(s.translationLines[0].words, '一二')
        assert.equal(s.romanizationLines[0].words, 'jia yi')
    }
})

test('a newly available LX fallback survives rejection of the previous cached winner', () => {
    let now = 0
    const s = fixture({ Date: { now: () => now }, preferredSource: 'amll', readLxCache: true })
    s.startOnline()
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    s.reply('qqMusicId=m21', partialTtml)
    s.replyRpc('DoSearchForQQMusicLite', null)
    s.reply('smartbox', null)
    s.reply('cloudsearch', null)
    s.reply('man=yes', null, 429)
    now = 61000
    s.refresh()
    s.resolveCache({ candidates: [{ lyric: '[00:01]甲乙' },
        { lyric: line, translation: '[00:01]一二', romanization: '[00:01]jia yi' }] })
    assert.equal(s.selected.coverage, .5)
    s.reply('lyrics/search', null)
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 130 }))
    assert.equal(s.lines.length, 2)
    assert.equal(s.translationLines[0].words, '一二')
    assert.equal(s.romanizationLines[0].words, 'jia yi')
})

test('rejecting the held recording immediately reveals the valid QQ upgrade', () => {
    const finer = { lyric: '[00:01]<0,200>甲<200,200>乙<400,300>丙\n[01:20]丙丁' }
    for (const legacy of [null, finer]) {
        const s = fixture({ preferredSource: 'amll', MediaStore: { playhead: 5 } })
        s.startOnline()
        s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10] }] } })
        s.reply('ncmMusicId=10', { status: 200, data: { lyrics:
            '<tt><body><p begin="1s">旧词</p><p begin="80s">丙丁</p></body></tt>' } })
        s.replyRpc('DoSearchForQQMusicLite', qq)
        s.replyRpc('GetPlayLyricInfo', rpc({ lyric: words.split('\n')[0] + '\n[01:20]丙丁' }))
        s.reply('songmid=m21', legacy)
        s.reply('qqMusicId=m21', null)
        s.reply('qqMusicId=21', null)
        const expected = legacy ? '甲乙丙' : '甲乙'
        assert.equal(s.lines[0].words, expected)
        assert.equal(s.displayLines[0].words, '旧词')
        s.reply('cloudsearch', search(ncm(10, 130000)))
        assert.equal(s.displayLines[0].words, expected)
        assert.equal(s.displayLines[0].estimated, false)
    }
})

test('a duration correction can reject held lyrics after the new recording has completed', () => {
    const s = fixture({ preferredSource: 'qq', MediaStore: { playhead: 5 }, lookupDuration: 100 })
    s.startOnline()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 97 }))
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: line.replace('甲乙', '旧词') }))
    s.reply('songmid=m21', null)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', null)
    s.reply('cloudsearch', search(ncm(10)))
    s.reply('v1?id=10', { yrc: { lyric: yrc } })
    assert.equal(s.request, null)
    assert.equal(s.displayLines[0].words, '旧词')
    s.duration = 103
    s.checkDuration()
    assert.equal(s.displayLines[0].words, '甲乙')
    assert.equal(s.selected.complete, true)
})

test('QQ recordings filtered out during search still constrain AMLL uploads', () => {
    const s = fixture({ remainingSources: ['amll'] })
    s.offer({ lines: s.parseLrc(line) })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval: 104 }))
    s.reply('smartbox', null)
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    assert.match(s.request.url, /lyrics\/search/)
    s.cancel()
    s.trackKey = 'next'
    s.clearLyrics()
    s.searchAmll(Match.amllQueries(target))
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: ['m21'] }] } })
    s.reply('qqMusicId=m21', ttml)
    assert.equal(s.selected.complete, true)
})

test('a sparse smartbox hit cannot undo an earlier recording check through QQ or direct AMLL', () => {
    for (const interval of [104, 130]) {
        const s = fixture({ remainingSources: ['amll'] })
        const rows = s.parseLrc(line)
        s.offer({ lines: rows })
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, interval }))
        s.reply('smartbox', { data: { song: { itemlist: [{ ...qqSong, id: undefined, interval: undefined }] } } })
        if (s.request?.body)
            s.replyRpc('get_song_detail_yqq', null)
        if (s.request.url.includes('songmid='))
            s.reply('songmid=m21', null)
        if (s.request.url.includes('lyrics/get'))
            s.reply('qqMusicId=m21', ttml)
        assert.equal(s.lines, rows)
        assert.match(s.request.url, /lyrics\/search/)
    }
})

test('a numeric QQ candidate cannot reuse an ID rejected by the preceding mid detail', () => {
    const s = fixture({ remainingSources: ['amll'] })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch({ ...qqSong, id: undefined }, { ...qqSong, mid: undefined }))
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, interval: 130 } }))
    assert.match(s.request.url, /lyrics\/search/)
})

test('a broader AMLL search cannot drop the constraint on an alternate ID', () => {
    const s = fixture({ remainingSources: ['amll', 'kugou'] })
    s.offer({ lines: s.parseLrc(line) })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', sparseQQ)
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, interval: 130 } }))
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10], qqMusicIds: ['m21'] }] } })
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10] }] } })
    assert.match(s.request.url, /krcs\.kugou/)
})

test('alternate AMLL IDs inherit the confidence of a previously probed QQ mid', () => {
    const s = fixture({ remainingSources: ['amll', 'kugou'] })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', sparseQQ)
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, interval: 104 } }))
    s.reply('songmid=m21', null)
    s.reply('qqMusicId=m21', null)
    s.reply('lyrics/search', { data: { items: [{ ...upload, ncmMusicIds: [10, 11], qqMusicIds: ['m21'] }] } })
    s.reply('ncmMusicId=10', null, 404)
    s.reply('ncmMusicId=11', ttml)
    assert.equal(s.selected.confident, false)
    assert.equal(s.selected.complete, false)
    assert.match(s.request.url, /krcs\.kugou/)
})

test('a same-mid QQ detail below the ranking cutoff cannot supply legacy or AMLL lyrics', () => {
    const s = fixture({ target: { ...target, album: 'Disc' }, remainingSources: ['amll'] })
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', sparseQQ)
    s.replyRpc('get_song_detail_yqq', rpc({ track_info: { ...qqSong, album: 'Anthology', interval: 104 } }))
    s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: [21] }] } })
    s.reply('lyrics/search', null)
    s.reply('lrclib.net', [{ trackName: 'Sample', artistName: 'Lyra', duration: 100, syncedLyrics: line }])
    assert.equal(s.cache.get(s.trackKey).lines[0].words, '甲乙')
})

test('partial QRC checks legacy LRC then AMLL by both IDs before the next QQ song', () => {
    const s = fixture()
    s.searchQQ()
    s.replyRpc('DoSearchForQQMusicLite', qqSearch(qqSong, { ...qqSong, id: 22, mid: 'm22' }))
    s.replyRpc('GetPlayLyricInfo', rpc({ lyric: '[1000,900]甲(1000,400)乙(1400,500)\n[80000,550]丙丁' }))
    assert.equal(s.selected.coverage, .5)
    s.reply('songmid=m21', { lyric: line })
    assert.equal(s.selected.marks, 1)
    s.reply('qqMusicId=m21', null)
    s.reply('qqMusicId=21', null)
    const param = s.replyRpc('GetPlayLyricInfo', rpc({ lyric: qrc }))
    assert.equal(param.songID, 22)
    assert.equal(s.request, null)
    assert.equal(s.selected.complete, true)
})

test('QQ rate limiting stops all further QQ calls but keeps known IDs for AMLL', () => {
    for (const stage of ['detail', 'native', 'legacy', 'legacy-code']) {
        const s = fixture({ remainingSources: ['amll', 'kugou'] })
        const first = stage === 'detail' ? { ...qqSong, id: undefined } : qqSong
        const response = qqSearch(first, first, { ...qqSong, id: 22, mid: 'm22' })
        assert.deepEqual(Array.from(s.qqCandidates(response), item => item.mid), ['m21', 'm22'])
        s.searchQQ()
        s.replyRpc('DoSearchForQQMusicLite', response)
        if (stage === 'detail')
            s.replyRpc('get_song_detail_yqq', null, 429)
        else if (stage === 'native')
            s.replyRpc('GetPlayLyricInfo', { code: 0, request: { code: 2001 } })
        else {
            s.replyRpc('GetPlayLyricInfo', null)
            s.reply('songmid=m21', { code: 2001 }, stage === 'legacy' ? 429 : 200)
        }
        s.reply('qqMusicId=m21', null)
        if (first.id)
            s.reply('qqMusicId=21', null)
        assert.ok(s.request.url.includes('lyrics/search'))
    }
})

test('a matching KuGou keyword result upgrades line lyrics directly with KRC and both auxiliaries', () => {
    const s = fixture()
    s.resolveCache({ lyric: line })
    s.reply('cloudsearch', null, 429)
    s.reply('musicu.fcg', null, 429)
    s.reply('lyrics/search', null)
    s.reply('man=yes', index({ ...hit, id: 32, song: 'Sample (Live)' }, hit))
    assert.match(s.request.url, /id=31&accesskey=aB3/)
    s.reply('fmt=krc', download(krc))
    checkNativeTrack(s)
})

test('a failed KuGou keyword hit can still find packed KRC by hash without repeating downloads', () => {
    const s = fixture({ preferredSource: 'kugou' })
    s.startOnline()
    s.reply('man=yes', index(hit))
    s.reply('fmt=krc', download('invalid timing'))
    s.reply('fmt=lrc', download(line))
    s.reply('songsearch.kugou.com', { status: 1, error_code: 0, data: { lists: [
        { fileHash: 'A1', songName: 'Sample', artists: [{ name: 'Lyra' }], timeLength: 100000 }
    ] } })
    s.reply('hash=A1', index(hit, { ...hit, id: 32 }))
    assert.match(s.request.url, /id=32&/)
    s.reply('fmt=krc', { ...download(''), content: sample('lyrics.krc.base64') })
    assert.equal(s.request, null)
    assert.equal(s.selected.complete, true)
    assert.equal(s.displayLines[0].estimated, false)
    assert.equal(s.displayLines[0].units[1].start, .4)
})

test('KuGou can return LRC directly for fmt=krc without a second download', () => {
    const s = fixture()
    s.searchKugou()
    s.reply('man=yes', index(hit))
    s.reply('fmt=krc', download(line))
    s.reply('songsearch.kugou.com', null)
    assert.equal(s.request, null)
    assert.equal(s.lines[1].words, '丙丁')
    assert.equal(s.selected.marks, 0)
})

test('KuGou rechecks recording metadata before trying the catalogue hash and LRC fallback', () => {
    const s = fixture()
    s.searchKugou()
    s.reply('man=yes', index({ ...hit, singer: 'Another' }, { ...hit, id: 32, duration: 125000 }))
    s.reply('songsearch.kugou.com', { status: 1, error_code: 0, data: { lists: [
        { hash: 'B2', songname: 'Sample (Live)', singername: 'Lyra', duration: 100 },
        { hash: 'A1', songname: 'Sample', singername: 'Lyra', duration: 100 }
    ] } })
    s.reply('hash=A1', index({ ...hit, id: 32, hash: 'B2' }, { id: hit.id, accesskey: hit.accesskey }))
    assert.match(s.request.url, /id=31&accesskey=aB3/)
    s.reply('fmt=krc', download('invalid timing'))
    s.reply('fmt=lrc', download(line))
    assert.equal(s.request, null)
    assert.equal(s.lines[1].words, '丙丁')
    assert.equal(s.displayLines[0].estimated, true)
})

test('KuGou checks the index against the playing track as well as the catalogue', () => {
    const s = fixture()
    s.offer({ lines: s.parseLrc(line) })
    s.searchKugou()
    s.reply('man=yes', index())
    s.reply('songsearch.kugou.com', { status: 1, error_code: 0, data: { lists: [
        { hash: 'A1', songname: 'Sample', singername: 'Lyra', duration: 103 }
    ] } })
    s.reply('hash=A1', index({ ...hit, duration: 108000 }, { ...hit, duration: 104000 }))
    assert.equal(s.request, null)
    assert.equal(s.selected.marks, 0)
})

test('the cached KuGou hash match must still agree with the lyric index', () => {
    const s = fixture()
    s.searchKugou()
    s.reply('man=yes', index())
    s.reply('songsearch.kugou.com', { status: 1, error_code: 0, data: { lists: [
        { hash: 'A1', songname: 'Sample', singername: 'Lyra', duration: 103 }
    ] } })
    s.reply('hash=A1', index({ ...hit, duration: 98000 }))
    s.reply('fmt=krc', download(krc))
    assert.equal(s.selected.complete, true)
    assert.ok(!JSON.stringify(s.selected).includes(hit.accesskey))
    s.duration = 104
    s.refresh()
    assert.equal(s.selected, null)
})

test('KuGou failures never trigger redundant line lookups or clear existing lyrics', () => {
    for (const stage of ['keyword', 'download', 'malformed']) {
        const s = fixture()
        s.offer({ lines: s.parseLrc(line) })
        const rows = s.lines
        s.searchKugou()
        if (stage === 'keyword')
            s.reply('man=yes', { errcode: 20028 })
        else {
            s.reply('man=yes', index(hit))
            if (stage === 'download')
                s.reply('fmt=krc', null, 429)
            else {
                s.reply('fmt=krc', download('invalid timing'))
                s.reply('songsearch.kugou.com', null)
            }
        }
        assert.equal(s.request, null)
        assert.equal(s.cache.get('key').lines, rows)
    }
})

test('late native lyrics cannot update the next track or its cache', () => {
    for (const provider of ['QQ', 'KuGou']) {
        const s = fixture()
        if (provider === 'QQ') {
            s.searchQQ()
            s.reply('musicu.fcg', qq)
        } else {
            s.searchKugou()
            s.reply('man=yes', index(hit))
        }
        const previous = s.request
        s.cancel()
        s.trackKey = 'next'
        s.startOnline()
        const next = s.request
        previous.reply(provider === 'QQ' ? rpc({ lyric: qrc }) : download(krc))
        assert.equal(previous.aborted, true)
        assert.equal(s.request, next)
        assert.equal(s.lines.length, 0)
        assert.equal(s.cache.has('next'), false)
        assert.equal(s.cache.get('key')?.at, undefined)
        assert.equal(s.cache.get('key')?.lines, undefined)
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

test('consecutive AMLL upgrades keep QQ auxiliaries only for the original ID pair', () => {
    for (const same of [true, false]) {
        const s = fixture({ preferredSource: 'qq' })
        s.startOnline()
        s.replyRpc('DoSearchForQQMusicLite', qq)
        s.replyRpc('GetPlayLyricInfo', rpc({ lyric: line, trans: '[00:01]一二', roma: '[00:01]jia yi' }))
        s.reply('songmid=m21', null)
        s.reply('qqMusicId=m21', partialTtml)
        assert.equal(s.selected.coverage, .5)
        if (!same) {
            s.reply('qqMusicId=21', null)
            s.reply('cloudsearch', null)
            s.reply('lyrics/search', { data: { items: [{ ...upload, qqMusicIds: [22] }] } })
        }
        s.reply(same ? 'qqMusicId=21' : 'qqMusicId=22', ttml)
        assert.equal(s.selected.complete, true)
        assert.equal(s.translationLines[0]?.words, same ? '一二' : undefined)
        assert.equal(s.romanizationLines[0]?.words, same ? 'jia yi' : undefined)
        s.refresh()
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
        const s = fixture({ remainingSources: ['kugou'] })
        s.offer({ lines: s.parseLrc(line) })
        s.searchAmll(Match.amllQueries(target))
        s.reply('lyrics/search', { data: { items: [
            { musicNames: ['Sample'], artistNames: ['Lyra'], ncmMusicIds: [10], qqMusicIds: ['m22'] }
        ] } })
        s.reply('ncmMusicId=10', null, status)
        if (status === 404)
            s.reply('qqMusicId=m22', ttml)
        else
            s.reply('krcs.kugou.com/search', null, 429)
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

test('consecutive upgrades cannot postpone the first pending cue', () => {
    const s = fixture({ MediaStore: { playhead: 10 } })
    s.offer({ lines: s.parseLrc(line.replace('01:20', '00:30')) })
    s.offer({ lines: s.parseLrc(words + '\n[00:15]甲乙') })
    assert.equal(s.holdEnd, 15)
    s.offer({ lines: s.parseLrc(words + '\n[00:25]<0,400>甲<400,500>乙') })
    assert.equal(s.lines[1].at, 25)
    assert.equal(s.displayLines[1].at, 30)
    assert.equal(s.holdEnd, 15)
})

test('a refused provider keeps known AMLL IDs and cools down for five minutes across tracks', () => {
    let now = 1000
    const s = fixture({ Date: { now: () => now } })
    s.startOnline()
    s.reply('cloudsearch', search(ncm(10)))
    s.reply('v1?id=10', null, 403)
    s.reply('ncmMusicId=10', null, 404)
    s.reply('musicu.fcg', qq)
    s.replyRpc('GetPlayLyricInfo', { code: 0, request: { code: 2001 } })
    s.reply('qqMusicId=m21', ttml)
    assert.equal(s.selected.complete, true)

    now += 299999
    s.clearLyrics()
    s.trackKey = 'next'
    s.startOnline()
    s.reply('lyrics/search', null, 429)
    s.reply('man=yes', { errcode: 20028 })
    s.reply('lrclib.net', [])
    s.reply('search.kuwo.cn', null)
    s.clearLyrics()
    s.startOnline()
    assert.match(s.request.url, /lrclib\.net/)
    s.cancel()

    now++
    s.startOnline()
    s.reply('cloudsearch', null)
    s.reply('musicu.fcg', null)
    s.reply('smartbox', null)
    assert.match(s.request.url, /lrclib\.net/)
})

test('the configured NetEase API and public service have separate cooldowns', () => {
    const s = fixture({ neteaseApi: 'https://test.invalid' })
    s.startOnline()
    s.reply('test.invalid', null)
    s.reply('music.163.com', { code: -460 })
    s.cancel()
    s.startOnline()
    s.reply('test.invalid', search(ncm(10)))
    s.reply('lyric/new', { yrc: { lyric: yrc } })
    assert.equal(s.selected.complete, true)

    const other = fixture({ neteaseApi: 'https://test.invalid' })
    other.startOnline()
    other.reply('test.invalid', null, 429)
    other.cancel()
    other.startOnline()
    assert.match(other.request.url, /music\.163\.com/)
})

test('only consecutive transport failures count, including timeouts but excluding cancellations', () => {
    const s = fixture()
    const attempt = () => {
        s.cancel()
        s.startOnline()
        assert.match(s.request.url, /cloudsearch/)
    }
    attempt()
    s.expire()
    attempt()
    s.reply('cloudsearch', null, 503)
    attempt()
    s.reply('cloudsearch', null, 404)
    attempt()
    s.reply('cloudsearch', null, 0)
    attempt()
    const cancelled = s.request
    attempt()
    cancelled.reply(null, 403)
    s.expire()
    attempt()
    s.expire()
    s.cancel()
    s.startOnline()
    assert.match(s.request.url, /musicu\.fcg/)
})
