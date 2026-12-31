.pragma library
.import "LyricsMatch.js" as Match

function keyword(value) {
    return encodeURIComponent(value.trim().slice(0, 200).replace(/[\uD800-\uDBFF]$/, ""))
}

function durationParam(seconds) {
    const ms = Math.round(seconds * 1000)
    return ms > 0 && Number.isFinite(ms) ? "&duration=" + ms : ""
}

// Search the public lyric index directly before trying a catalogue lookup.
function keywordUrl(target) {
    const term = [target.title, target.artists[0]].filter(Boolean).join(" ")
    return "https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword=" + keyword(term)
        + durationParam(target.duration)
}

// Follow Folia's recording-hash lookup with the HTTPS web catalogue.
function searchUrl(title) {
    return "https://songsearch.kugou.com/song_search_v2?keyword=" + keyword(title) + "&page=1&pagesize=20"
}

function limited(data) {
    return [data?.status, data?.errcode, data?.error_code].some(value => [429, 20028].includes(Number(value)))
        || [data?.error_msg, data?.errmsg, data?.error, data?.msg].some(value =>
            typeof value === "string" && value.includes("本次请求需要验证"))
}

function success(data, status) {
    const code = data?.errcode ?? data?.error_code
    // The lyric service can mirror the HTTP status in errcode.
    const ok = code === 0 || code === "0"
        || (status === 200 && (code === undefined || code === 200 || code === "200"))
    return (data?.status === status || data?.status === String(status))
        && ok && !limited(data)
}

function text(value) {
    return typeof value === "string" ? value.trim() : ""
}

function numberId(value) {
    const id = Number.isSafeInteger(value) ? String(value) : text(value)
    return /^\d{1,20}$/.test(id) && !/^0+$/.test(id) ? id : ""
}

function seconds(value, milliseconds = false) {
    const n = typeof value === "number" ? value : Number(text(value))
    if (!Number.isFinite(n) || n <= 0)
        return 0
    // Catalogue entries use either unit. Lyric search always reports ms,
    // even for clips shorter than ten seconds.
    return milliseconds || n >= 10000 ? n / 1000 : n
}

function songs(data) {
    if (!success(data, 1) || !Array.isArray(data.data?.lists))
        return []
    const songs = []
    const seen = new Set()
    for (const item of data.data.lists) {
        const id = text(item?.hash || item?.FileHash || item?.fileHash || item?.Hash
            || item?.audio_hash || item?.audioHash || item?.kgHash).toUpperCase()
        if (!/^[A-Z0-9]{1,64}$/.test(id) || seen.has(id))
            continue
        const singers = Match.list(item.singerinfo || item.singers || item.Singers || item.authors || item.artists || item.Singer)
        let artists = singers.map(singer => {
            const base = singer?.base || singer
            return text(base?.name || base?.author_name || base?.singername || base)
        }).filter(Boolean)
        if (!artists.length)
            artists = Match.credits(text(item.singername || item.SingerName || item.author_name || item.Singer))
        let title = text(item.songname || item.SongName || item.songName || item.ori_audio_name || item.oriAudioName
            || item.OriSongName || item.filename || item.FileName || item.fileName || item.name || item.audio_name)
        if (!title)
            continue
        const combined = /^(.+?)\s+-\s+(.+)$/.exec(title)
        if (!artists.length && combined)
            artists = Match.credits(combined[1])
        title = Match.songTitle(title, artists.join(", "))
        const suffix = text(item.suffix || item.Suffix || item.trans_param?.songname_suffix)
        if (suffix && !Match.key(title).endsWith(Match.key(suffix)))
            title += " " + suffix
        const album = text(item.album_name || item.albumname || item.AlbumName || item.albumName)
        const duration = seconds(item.duration || item.Duration || item.timelen || item.timelength || item.timeLength || item.time_length)
        const albumAudioId = numberId(item.album_audio_id || item.albumAudioId || item.AlbumAudioID)
            || numberId(item.mixsongid || item.mixSongId || item.MixSongID)
        songs.push({ id, title, artists, album, duration, albumAudioId })
        seen.add(id)
    }
    return songs
}

function lyricUrl(song) {
    const albumAudioId = numberId(song.albumAudioId)
    return "https://krcs.kugou.com/search?ver=1&man=no&client=mobi&hash=" + encodeURIComponent(song.id)
        + durationParam(song.duration)
        + (albumAudioId ? "&album_audio_id=" + albumAudioId : "")
}

function choices(data) {
    return success(data, 200) ? Match.list(data.candidates) : []
}

function downloadKey(item) {
    const id = numberId(item?.id)
    const accessKey = text(item?.accesskey)
    return id && /^[A-Za-z0-9]{1,64}$/.test(accessKey) ? { id, accessKey } : null
}

// A keyword hit has no prior recording check. Require both credits and
// title, then let the store rank these against the current media metadata.
function lyrics(data) {
    const results = []
    const seen = new Set()
    for (const item of choices(data)) {
        const candidate = downloadKey(item)
        if (!candidate || seen.has(candidate.id))
            continue
        const singer = text(item.singer)
        const artists = Match.credits(singer)
        const title = Match.songTitle(text(item.song), singer)
        if (!artists.length || !Match.key(title))
            continue
        results.push({ id: candidate.id, candidate, title, artists, album: text(item.album || item.album_name),
            duration: seconds(item.duration, true) })
        seen.add(candidate.id)
    }
    return results
}

// The search is scoped to one recording. Accept a bare ID/key pair, but
// reject conflicting metadata when the server supplies it.
function candidate(data, song, target = song, probed = null) {
    const confident = Match.confident(target, song)
    for (const item of choices(data)) {
        const pair = downloadKey(item)
        if (!pair || probed?.has("kugou:" + pair.id))
            continue
        const hash = text(item.hash).toUpperCase()
        if (hash && hash !== song.id)
            continue
        const singer = text(item.singer)
        const title = Match.songTitle(text(item.song), singer) || song.title
        const artists = singer ? Match.credits(singer) : song.artists
        const actual = { title, artists, album: text(item.album || item.album_name) || song.album,
            duration: seconds(item.duration, true) || song.duration }
        // A catalogue match and an index match can each be within tolerance
        // and still refer to a recording too far from the playing track.
        if (Match.assess(song, actual) && (confident ? Match.confident(target, actual) : Match.rank(target, [actual]).length))
            return { id: pair.id, accessKey: pair.accessKey, recording: actual }
    }
    return null
}

function downloadUrl(candidate, format) {
    return "https://lyrics.kugou.com/download?ver=1&client=pc&id=" + candidate.id
        + "&accesskey=" + candidate.accessKey + "&fmt=" + (format === "lrc" ? "lrc" : "krc") + "&charset=utf8"
}

function content(data) {
    if (!success(data, 200) || typeof data.content !== "string" || data.content.length > 2 * 1024 * 1024)
        return ""
    const base64 = data.content.replace(/\s/g, "")
    return base64.length % 4 === 0 && /^[A-Za-z0-9+/]+={0,2}$/.test(base64) ? base64 : ""
}
