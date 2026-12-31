const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function load(name, imports = {}) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const context = vm.createContext(imports)
    vm.runInContext(fs.readFileSync(file, 'utf8').replace(/^\.(pragma|import) .+$/gm, ''), context, { filename: file })
    return context
}

const Match = load('LyricsMatch.js')
const Kugou = load('LyricsKugou.js', { Match })
const target = { title: 'Count', artists: ['Alpha', 'Beta'], album: 'Numbers', duration: 90 }
const item = {
    hash: 'a10', songname: 'Count', singername: 'Alpha、Beta', album_name: 'Numbers',
    duration: 90, album_audio_id: '314', mixsongid: 123
}
const search = (...lists) => ({ status: 1, error_code: 0, data: { lists } })
const choice = { id: 101, accesskey: 'aB3' }
const [song] = Kugou.songs(search(item))

test('KuGou requests the lyric index with the title, lead artist and milliseconds', () => {
    const url = new URL(Kugou.keywordUrl({ ...target, duration: 90.125 }))
    assert.equal(url.origin + url.pathname, 'https://krcs.kugou.com/search')
    assert.deepEqual(Object.fromEntries(url.searchParams),
        { ver: '1', man: 'yes', client: 'mobi', keyword: 'Count Alpha', duration: '90125' })
    assert.doesNotMatch(Kugou.keywordUrl({ ...target, duration: 0 }), /duration=/)
})

test('KuGou lyric hits require named songs and singers before matching the recording', () => {
    const good = { ...choice, song: 'Count', singer: 'Alpha、Beta', duration: '90000' }
    const data = { status: 200, errcode: 200, candidates: [
        null, choice, { ...good, singer: '' }, { ...good, song: '' }, { ...good, accesskey: '' },
        { ...good, id: 102, song: 'Count (Live)' }, { ...good, id: 103, singer: 'Gamma' },
        { ...good, id: 104, duration: 105000 }, good, good
    ] }
    const hits = Kugou.lyrics(data)
    assert.equal(hits.length, 4)
    const ranked = Match.rank(target, hits)
    assert.equal(ranked.length, 1)
    assert.equal(Match.confident(target, ranked[0]), true)
    assert.equal(ranked[0].duration, 90)
    assert.deepEqual(structuredClone(ranked[0].candidate), { id: '101', accessKey: 'aB3' })
    assert.equal(Kugou.lyrics({ status: 200, candidates: [{ ...good, duration: 7500 }] })[0].duration, 7.5)
    for (const reply of [null, {}, { ...data, errcode: 3 }, { ...data, status: 429 }, { ...data, error_code: 20028 }])
        assert.equal(Kugou.lyrics(reply).length, 0)
})

test('KuGou searches one unsigned page and narrows the lookup using the matched recording', () => {
    const query = new URL(Kugou.searchUrl('  A & B / 雨  '))
    assert.equal(query.origin + query.pathname, 'https://songsearch.kugou.com/song_search_v2')
    assert.deepEqual(Object.fromEntries(query.searchParams),
        { keyword: 'A & B / 雨', page: '1', pagesize: '20' })
    assert.equal(new URL(Kugou.searchUrl('x'.repeat(199) + '🚀')).searchParams.get('keyword'), 'x'.repeat(199))
    assert.deepEqual(structuredClone(song), { ...target, id: 'A10', albumAudioId: '314' })
    const lyric = new URL(Kugou.lyricUrl(song))
    assert.equal(lyric.origin + lyric.pathname, 'https://krcs.kugou.com/search')
    assert.deepEqual(Object.fromEntries(lyric.searchParams),
        { ver: '1', man: 'no', client: 'mobi', hash: 'A10', duration: '90000', album_audio_id: '314' })
    assert.doesNotMatch(Kugou.lyricUrl({ id: 'B', albumAudioId: '12&foo' }), /duration|album_audio_id/)
})

test('KuGou keeps version labels, combined names and durations in seconds, deduplicated by hash', () => {
    const songs = Kugou.songs(search(
        { ...item, trans_param: { songname_suffix: '(Live)' } },
        { ...item, hash: 'A10' },
        { hash: 'A11', filename: 'Alpha & Beta - Count', timelen: '90000', mixsongid: 17, albumname: 'Numbers' },
        { FileHash: 'B', SongName: 'Count (Live)', Suffix: '(Live)', SingerName: 'Alpha', AlbumAudioID: 14 },
        { ...item, hash: 'A&10' }, { hash: 'A' }, null
    ))
    assert.equal(songs.length, 3)
    assert.equal(songs[0].title, 'Count (Live)')
    assert.deepEqual(structuredClone(songs[1]), { ...target, id: 'A11', albumAudioId: '17' })
    assert.equal(songs[2].title, 'Count (Live)')
    assert.equal(songs[2].artists[0], 'Alpha')
    assert.equal(songs[2].albumAudioId, '14')
    assert.deepEqual(Array.from(Match.rank(target, songs), result => result.id), ['A11'])
})

test('KuGou rejects contradictory recording metadata and unusable lyric identifiers', () => {
    const invalid = [
        null, { id: 1 }, { ...choice, id: 1.1 }, { ...choice, id: '123&client=other' },
        { ...choice, accesskey: 'a b' }, { ...choice, accesskey: 'a'.repeat(65) },
        { ...choice, song: 'Count (Remix)' }, { ...choice, singer: 'Gamma' },
        { ...choice, duration: 106000 }, { ...choice, hash: 'A11' }
    ]
    const answer = { status: 200, candidates: invalid }
    assert.equal(Kugou.candidate(answer, song), null)
    const match = { ...choice, hash: 'a10', singer: 'Alpha / Beta', song: 'Count', duration: 90500 }
    const pair = Kugou.candidate({ status: 200, candidates: [...invalid, match] }, song)
    assert.deepEqual(structuredClone(pair), { id: '101', accessKey: 'aB3', recording: { ...target, duration: 90.5 } })
    const bare = Kugou.candidate({ status: 200, candidates: [choice] }, song)
    assert.deepEqual(structuredClone(bare), { id: '101', accessKey: 'aB3', recording: target })
    for (const fmt of ['krc', 'lrc']) {
        const url = new URL(Kugou.downloadUrl(pair, fmt))
        assert.equal(url.origin + url.pathname, 'https://lyrics.kugou.com/download')
        assert.deepEqual(Object.fromEntries(url.searchParams),
            { ver: '1', client: 'pc', id: '101', accesskey: 'aB3', fmt, charset: 'utf8' })
    }
})

test('KuGou recognizes verification and throttling, discarding errors and malformed content', () => {
    const download = { status: 200, error_code: 0, content: ' YWJj\nZA== ' }
    assert.equal(Kugou.content(download), 'YWJjZA==')
    assert.equal(Kugou.content({ status: 200, errcode: 200, content: download.content }), 'YWJjZA==')
    assert.equal(Kugou.content({ status: 200, content: download.content }), 'YWJjZA==')
    for (const refusal of [{ errcode: '20028' }, { error_msg: '本次请求需要验证' }, { status: 429 }]) {
        assert.equal(Kugou.limited(refusal), true)
        assert.equal(Kugou.songs({ ...search(item), ...refusal }).length, 0)
        assert.equal(Kugou.candidate({ status: 200, candidates: [choice], ...refusal }, song), null)
        assert.equal(Kugou.content({ ...download, ...refusal }), '')
    }
    for (const reply of [null, {}, { ...search(item), errcode: 2 }, { ...search(item), status: 0 }])
        assert.equal(Kugou.songs(reply).length, 0)
    for (const reply of [null, {}, { ...download, status: 404 }, { ...download, error_code: 1 },
        { ...download, content: 'AA=A' }, { ...download, content: 'A'.repeat(2 ** 21 + 4) }])
        assert.equal(Kugou.content(reply), '')
})
