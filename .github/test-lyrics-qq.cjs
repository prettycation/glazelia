const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function load(name, imports = {}) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const source = fs.readFileSync(file, 'utf8').replace(/^\.pragma library\r?\n/, '')
    const context = vm.createContext(imports)
    vm.runInContext(source, context, { filename: file })
    return context
}

const Qt = { btoa: value => Buffer.from(value, 'utf8').toString('base64') }
const QQ = load('LyricsQQ.js', { Qt })
const Match = load('LyricsMatch.js')
const target = { title: 'Count', artists: ['Alpha', 'Beta'], album: 'Numbers', duration: 90 }
const item = {
    title: 'Count', name: 'Count', id: 123, mid: '003AB',
    singer: [{ name: 'Alpha' }, { title: 'Beta' }], album: { name: 'Numbers' }, interval: 90
}

function musicu(...items) {
    return { code: 0, request: { code: 0, data: { body: { item_song: items } } } }
}

test('QQ Lite searches for songs on one bounded page without breaking surrogate pairs', () => {
    const { request } = JSON.parse(JSON.stringify(QQ.searchBody('  Count Alpha  ')))
    assert.equal(request.module, 'music.search.SearchCgiService')
    assert.equal(request.method, 'DoSearchForQQMusicLite')
    assert.equal(request.param.query, 'Count Alpha')
    assert.equal(request.param.search_type, 7)
    assert.equal(request.param.page_num, 1)
    assert.equal(request.param.num_per_page, 20)
    assert.equal(QQ.searchBody('a'.repeat(75)).request.param.query.length, 60)
    assert.equal(QQ.searchBody('a'.repeat(59) + '🚀').request.param.query, 'a'.repeat(59))
})

test('QQ detail preserves numeric-looking mids and reads only successful RPC replies', () => {
    const { request } = QQ.detailBody('00234')
    assert.equal(request.module, 'music.pf_song_detail_svr')
    assert.equal(request.method, 'get_song_detail_yqq')
    assert.deepEqual(structuredClone(request.param), { song_mid: '00234', song_type: 0 })
    const data = { track_info: { ...item, mid: '00234' } }
    const reply = { code: '0', request: { code: 0, data } }
    assert.equal(QQ.result(reply), data)
    assert.equal(QQ.result({ ...reply, code: 500 }), null)
    assert.equal(QQ.result({ ...reply, request: { code: 500, data } }), null)
})

test('QQ requests native lyrics and both auxiliaries with UTF-8 metadata and a numeric ID', () => {
    const song = QQ.normalize({ ...item, title: '测试🚀', interval: 90.75,
        singer: [{ name: '甲' }, { name: 'Béta' }], album: { title: '专辑' } })
    const { request } = QQ.lyricBody(song)
    assert.equal(request.module, 'music.musichallSong.PlayLyricInfo')
    assert.equal(request.method, 'GetPlayLyricInfo')
    const { songID, songName, singerName, albumName, interval, qrc, trans, roma } = request.param
    assert.equal(songID, 123)
    assert.equal(interval, 90)
    assert.deepEqual([qrc, trans, roma], [1, 1, 1])
    assert.deepEqual([songName, singerName, albumName].map(value => Buffer.from(value, 'base64').toString('utf8')),
        ['测试🚀', '甲, Béta', '专辑'])
})

test('QQ accepts only positive decimal IDs that survive numeric conversion exactly', () => {
    const largest = String(Number.MAX_SAFE_INTEGER)
    const song = QQ.normalize({ ...item, id: largest })
    assert.equal(song.id, largest)
    assert.equal(QQ.lyricBody(song).request.param.songID, Number.MAX_SAFE_INTEGER)
    for (const id of [0, -1, 1.5, '0', '0123', '-1', '1.5', '1e3', '9007199254740993', Number.MAX_SAFE_INTEGER + 1]) {
        const midOnly = QQ.normalize({ ...item, id })
        assert.equal(midOnly.id, '')
        assert.equal(midOnly.mid, item.mid)
        assert.equal(QQ.normalize({ ...item, id, mid: undefined }), null)
    }
})

test('QQ keeps the versioned title and ranks multiple singers and durations in seconds', () => {
    const songs = QQ.songs(musicu({ ...item, title: 'Count (Live)', id: 124 }, item))
    assert.equal(songs[0].title, 'Count (Live)')
    assert.deepEqual(structuredClone(songs[1]), { ...target, id: '123', mid: '003AB', titles: [] })
    assert.deepEqual(Array.from(Match.rank(target, songs), song => song.id), ['123'])
    const other = QQ.songs(musicu({
        songname: 'Count', songId: '456', songmid: '00234', duration: '90',
        singers: [{ singername: 'Alpha' }, 'Beta'], album: { title: 'Numbers' }
    }))[0]
    assert.equal(other.mid, '00234')
    assert.equal(other.id, '456')
    assert.equal(Match.confident(target, other), true)
})

test('QQ smartbox and musicu can return just one of the two identifiers', () => {
    const itemlist = [{ name: 'Count', singer: 'Alpha / Beta', mid: '00AB' }]
    const [legacy] = QQ.songs({ code: 0, subcode: 0, data: { song: { itemlist } } })
    assert.equal(legacy.id, '')
    assert.equal(legacy.mid, '00AB')
    assert.equal(legacy.duration, 0)
    assert.equal(Match.confident(target, legacy), true)
    const songs = QQ.songs(musicu(null, {}, { id: 123 }, { title: 'Count', id: -7, mid: 'a&b' },
        { title: 'Count', songid: '123' }))
    assert.equal(songs.length, 1)
    assert.equal(songs[0].mid, '')
    assert.equal(songs[0].id, '123')
})

test('QQ never returns candidates on errors and distinguishes refusal from invalid data', () => {
    const data = musicu(item)
    for (const code of [2001, '2001', 429, '429']) {
        for (const reply of [{ ...data, code }, { ...data, request: { ...data.request, code } },
            { subcode: code, data: { song: { itemlist: [item] } } }]) {
            assert.equal(QQ.limited(reply), true, JSON.stringify(reply))
            assert.equal(QQ.songs(reply).length, 0)
        }
    }
    for (const reply of [null, {}, { ...data, code: 500 }, { ...data, code: undefined },
        { ...data, request: { ...data.request, code: 404 } }, { code: 1, data: { song: { itemlist: [item] } } }]) {
        assert.equal(QQ.limited(reply), false)
        assert.equal(QQ.songs(reply).length, 0)
    }
})
