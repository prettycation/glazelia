const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function library(name, imports = {}) {
    const file = path.join(__dirname, '../widgets/Shared', name)
    const context = vm.createContext(imports)
    vm.runInContext(fs.readFileSync(file, 'utf8').replace(/^\.(pragma|import) .+$/gm, ''), context, { filename: file })
    return context
}

const match = library('LyricsMatch.js')
const selection = library('LyricsSelection.js', { Timing: library('LyricsTiming.js') })

const track = { title: 'Main Theme', artists: ['Lyra'], album: 'Soundtrack', duration: 88 }
const pick = (song, target = track) => match.rank(target, [song])[0]

test('late word timing cannot displace a whole track but can follow a long intro', () => {
    const full = selection.quality([1, 21, 41, 70, 80].map(at => ({ at, words: '甲乙' })), 100)
    const timedUnits = [{ text: '甲', start: 0, end: .3 }, { text: '乙', start: .3, end: .6 }]
    const late = selection.quality([{ at: 0, words: '' },
        ...[70, 75, 80].map(at => ({ at, words: '甲乙', timedUnits }))], 100)
    assert.equal(late.complete, true)
    assert.equal(selection.prefer(late, null), true)
    assert.equal(selection.prefer(late, full), false)
    assert.equal(selection.prefer(full, late), true)
})

test('queries remove only credited artist labels and try translated titles without losing the edition', () => {
    const song = { ...track, title: 'Lyra — メインテーマ (Main Theme)', album: '未知专辑' }
    assert.deepEqual(Array.from(match.searchTerms(song, 'Lyra - Topic')), [
        'メインテーマ (Main Theme) Lyra', 'メインテーマ Lyra', 'Main Theme Lyra'
    ])
    assert.equal(match.songTitle('Other — Title', 'Lyra'), 'Other — Title')
    assert.equal(match.songTitle('Title ／ Lyra', 'Lyra'), 'Title')
    song.title = 'メインテーマ (Live)'
    assert.deepEqual(Array.from(match.searchTerms(song, 'Lyra')), ['メインテーマ (Live) Lyra'])
})

test('split and reordered singers match without treating a shared guest as the same recording', () => {
    const pair = { ...track, artists: ['Lyra', 'Nova'] }
    assert.equal(match.confident(pair, { title: pair.title, artists: 'Lyra / Nova' }), true)
    for (const value of ['Nova ／ Lyra', 'Lyra × Nova', 'Lyra＆Nova', 'Nova feat. Lyra', 'Lyra；Nova']) {
        const song = { ...pair, artists: [{ name: value }] }
        assert.equal(match.confident(pair, song), true, value)
    }
    assert.equal(pick({ ...track, artists: ['Other', 'Nova'] }, pair), undefined)
    assert.equal(pick({ ...track, artists: ['Nova'] }, pair), undefined)
    assert.equal(pick({ ...track, artists: ['Lyra・Nova'] }), undefined)
    assert.equal(pick(track, pair), track)
    assert.equal(match.confident(pair, track), false)
})

test('a translated title and a catalog artist alias together require a one-second match', () => {
    const song = match.netease({
        id: 42, name: 'メインテーマ (Main Theme)', dt: 89000,
        ar: [{ name: '琴', alias: ['Lyra'] }], al: { name: '原声带', tns: ['Soundtrack'] }
    })
    assert.equal(match.confident(track, song), true)
    assert.equal(pick({ ...song, duration: 89.001 }), undefined)
    assert.equal(pick({ ...song, duration: 0 }), undefined)
    assert.equal(pick(song, { ...track, artists: [] }), undefined)
    assert.equal(pick({ ...song, title: 'メインテーマ (Other Main Theme)' }), undefined)
    const single = { ...song, artists: ['Lyra'], duration: 91 }
    assert.equal(match.confident(track, single), true)
    assert.equal(pick({ ...single, duration: 91.001 }), undefined)
    assert.equal(match.confident(track, { ...song, title: track.title, duration: 91 }), true)
})

test('Mandarin and Cantonese editions are distinct from translated titles', () => {
    const song = title => ({ title, artists: ['Lyra'], duration: 100 })
    for (const [title, other] of [
        ['Sample (国语版)', 'Sample (粤语版)'],
        ['Sample (國語版)', 'Sample (粵語版)'],
        ['Sample (普通话版)', 'Sample'],
        ['主题曲 (Mandarin Version)', '主题曲 (Cantonese Version)']
    ]) {
        assert.equal(match.assess(song(title), song(other)), null, title)
    }
    assert.equal(match.confident(song('主题曲 (Main Theme)'), song('Main Theme')), true)
})

test('different title suffixes need evidence beyond a shared base title', () => {
    const song = title => ({ title, artists: ['Lyra'], duration: 100 })
    for (const [base, left, right] of [
        ['Sample', '国语', '粤语'],
        ['主题曲', 'English', 'Japanese'],
        ['The Long Journey Back Through the Mountains', 'One', 'Two']
    ]) {
        const target = song(base + ' (' + left + ')')
        const other = song(base + '（' + right + '）')
        assert.equal(match.assess(target, other), null, target.title)
        assert.equal(match.assess(target, { ...other, titles: [base] }), null, target.title)
        assert.equal(match.assess(target, { ...other, duration: 104 }), null, target.title)
    }
    const target = song('主题曲 (Main Theme)')
    const alias = { ...song('主题曲 (Title Theme)'), titles: [target.title] }
    assert.equal(match.confident(target, alias), true)
    assert.equal(match.assess(target, { ...alias, duration: 104 }), null)
    assert.equal(match.assess(target, { ...alias, artists: [{ name: '琴', alias: ['Lyra'] }], duration: 102 }), null)
    assert.equal(match.confident(target, song('Main Theme (主题曲)')), true)
    assert.equal(match.confident(target, song('主题曲（main-theme）')), true)
    assert.equal(match.confident(song('Main Theme'), target), true)
})

test('artist aliases must belong to a single credited singer', () => {
    const group = { ...track, artists: [{ name: 'Group', aliases: ['Lyra', 'Nova'] }] }
    assert.equal(pick(group, { ...track, artists: ['Lyra', 'Nova'] }), undefined)
    assert.equal(pick({ ...group, artists: [...group.artists, 'Nova'] }), undefined)
    assert.equal(pick({ ...track, artists: [{ name: 'Singer', alia: ['L'] }] }, { ...track, artists: ['L'] }), undefined)
    assert.equal(match.confident(track, { ...track, artists: ['角色（CV：Lyra）'] }), true)
})

test('aliases cannot bypass a version conflict, including two different live takes', () => {
    for (const edition of ['Live', '伴奏', 'Demo', 'English Version', 'Radio Edit', 'TV Size', 'Remix', 'Acoustic']) {
        const song = { ...track, title: track.title + ' (' + edition + ')', titles: [track.title] }
        assert.equal(pick(song), undefined, edition)
    }
    const live = { ...track, title: 'Main Theme (Live 2020)' }
    assert.equal(pick({ ...live, title: 'Main Theme (Live 2021)', titles: [live.title] }, live), undefined)
    const tv = { ...track, title: 'Main Theme (TV-Size)' }
    assert.equal(match.confident(tv, { ...track, title: 'Main Theme【TV Size】' }), true)
    const jp = { ...track, title: 'Main Theme (Japanese ver.)' }
    assert.equal(match.confident(jp, { ...track, title: 'MAIN THEME 〜Japanese ver.〜' }), true)
})

test('keep ordinary fallbacks but rank strong upgrades before them', () => {
    const smartbox = { title: 'Main Theme', artists: ['Lyra'] }
    const fuzzy = { ...track, title: 'Main Themes' }
    const partial = { ...track, artists: ['Lyra', 'Nova'] }
    const late = { ...track, duration: 92 }
    const other = { ...track, album: 'Compilation', duration: 90 }
    for (const song of [fuzzy, partial, late, other]) {
        assert.equal(pick(song), song)
        assert.equal(match.confident(track, song), false)
        assert.equal(match.rank(track, [song, smartbox])[0], smartbox)
    }
    assert.equal(match.confident(track, smartbox), true)
    assert.equal(match.confident({ ...track, artists: [] }, track), false)
    assert.equal(pick({ ...smartbox, album: 'Different release' }), undefined)
    assert.equal(pick({ ...track, duration: 93.001 }), undefined)
    assert.equal(pick({ ...track, artists: ['Other'] }), undefined)
    assert.equal(match.rank(track, [smartbox, track])[0], track)
})

test('AMLL accepts alternate artist spellings, preferring the exact release', () => {
    const entry = { id: '2', title: track.title, artists: ['琴', 'Lyre', 'Lyra'], album: track.album }
    const other = { ...entry, id: '1', album: 'Anthology' }
    assert.equal(match.amll(track, [other, entry]), entry)
    assert.equal(match.amll(track, [{ ...entry, artists: ['Other'] }]), null)
    assert.equal(match.amll(track, [{ ...entry, title: 'Main Theme (Live)' }]), null)
})

test('AMLL query retries shorten only the search title and encode each field', () => {
    const song = { ...track, title: 'A & B【Live】(2024)', artists: ['A/B', 'Nova'] }
    assert.deepEqual(Array.from(match.amllQueries(song)), [
        'musicName=' + encodeURIComponent(song.title) + '&artistName=A%2FB',
        'musicName=A%20%26%20B&artistName=A%2FB', 'musicName=A%20%26%20B'
    ])
    assert.deepEqual(Array.from(match.amllQueries(track)), [
        'musicName=Main%20Theme&artistName=Lyra', 'musicName=Main%20Theme'
    ])
    assert.equal(match.amllQueries({ ...track, artists: [] }).length, 0)
    assert.equal(match.amllQueries({ ...track, title: ' ' }).length, 0)
})

test('AMLL keeps multilingual names and distinct platform IDs from the first upload', () => {
    const item = {
        musicNames: ['主题曲', 'Ｍain Theme'], artistNames: ['琴', 'Lyra'],
        albumNames: ['原声带', 'Soundtrack'], ncmMusicIds: [17, '17', '19'], qqMusicIds: ['00mid']
    }
    const result = match.amllEntries(track, [
        item, { ...item, ncmMusicIds: [19, 17], qqMusicIds: [] },
        { ...item, ncmMusicIds: [21] }, { ...item, ncmMusicIds: [], qqMusicIds: [17] }
    ])
    assert.deepEqual(Array.from(result, entry => [entry.field, entry.id]), [
        ['ncmMusicId', '17'], ['qqMusicId', '17']
    ])
    assert.deepEqual(Array.from(result[0].ids, ref => [ref.field, ref.id]), [
        ['ncmMusicId', '17'], ['ncmMusicId', '19'], ['qqMusicId', '00mid']
    ])
    assert.equal(result[0].title, 'Ｍain Theme')
    assert.equal(result[0].album, 'Soundtrack')
    assert.equal(match.amll(track, result), result[0])
})

test('AMLL bridges matching uploads without linking other artists or editions', () => {
    const item = { musicNames: [track.title], artistNames: track.artists }
    const entries = match.amllEntries(track, [
        { ...item, artistNames: ['Nova'], ncmMusicIds: [10, 90] },
        { ...item, musicNames: [track.title, 'Main Theme (Live)'], qqMusicIds: ['m21', 'm91'] },
        { ...item, ncmMusicIds: [10, 11] },
        { ...item, qqMusicIds: ['m21', 'm22'] },
        { ...item, ncmMusicIds: [11], qqMusicIds: ['m22'] }
    ])
    assert.equal(entries.length, 1)
    assert.deepEqual(Array.from(entries[0].ids, ref => ref.id), ['10', '11'])
    assert.deepEqual(Array.from(entries[0].linkedIds).sort(),
        ['ncmMusicId:10', 'ncmMusicId:11', 'qqMusicId:m21', 'qqMusicId:m22'])
})

test('AMLL ignores malformed metadata and cannot upgrade a different version or a guest alone', () => {
    const item = { musicNames: [track.title], artistNames: ['Lyra'], qqMusicIds: ['00mid'] }
    const result = match.amllEntries(track, [
        null, { ...item, artistNames: [null, 42] }, { ...item, musicNames: track.title },
        { ...item, qqMusicIds: [{}, null, -1, 0, '1&arg=2'], ncmMusicIds: ['abc', 1.5] }, item
    ])
    assert.equal(result.length, 1)
    assert.equal(result[0].id, '00mid')
    assert.equal(match.amll({ ...track, artists: ['Lyra', 'Nova'] }, result), null)
    assert.equal(match.amll({ ...track, title: 'Main Theme (Live)' }, result), null)
    const live = { ...item, musicNames: ['主题曲 (Live)', track.title] }
    assert.equal(match.amll(track, match.amllEntries(track, [live])), null)
})
