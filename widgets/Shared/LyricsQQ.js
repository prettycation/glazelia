.pragma library

// Anonymous musicu requests, following Folia's packages/lyric-fallback/src/qq.
function rpc(module, method, param) {
    return {
        comm: { ct: 11, cv: "1003006", v: "1003006", tmeAppID: "qqmusiclight", uid: "0", udid: "0", format: "json" },
        request: { module, method, param }
    }
}

function searchBody(term) {
    const query = term.trim().slice(0, 60).replace(/[\uD800-\uDBFF]$/, "")
    return rpc("music.search.SearchCgiService", "DoSearchForQQMusicLite", {
        query, search_id: String(Date.now()), search_type: 7,
        num_per_page: 20, page_num: 1, page_id: 1,
        highlight: 0, nqc_flag: 0, grp: 1
    })
}

function detailBody(mid) {
    return rpc("music.pf_song_detail_svr", "get_song_detail_yqq", { song_mid: mid, song_type: 0 })
}

function lyricBody(song) {
    return rpc("music.musichallSong.PlayLyricInfo", "GetPlayLyricInfo", {
        songID: Number(song.id), interval: Math.floor(song.duration),
        songName: Qt.btoa(song.title), singerName: Qt.btoa(song.artists.join(", ")), albumName: Qt.btoa(song.album),
        ct: 19, cv: 2111, type: 0, crypt: 1, qrc: 1, trans: 1, roma: 1,
        lrc_t: 0, qrc_t: 0, trans_t: 0, roma_t: 0
    })
}

function success(code) {
    return code === 0 || code === "0"
}

function result(data) {
    return success(data?.code) && success(data.request?.code) ? data.request.data : null
}

function limited(data) {
    return [data?.code, data?.request?.code, data?.subcode].some(code => [429, "429", 2001, "2001"].includes(code))
}

function text(value) {
    return typeof value === "string" ? value.trim() : ""
}

function normalize(item, fallback = null) {
    const title = text(item?.title) || text(item?.name) || text(item?.songname) || fallback?.title
    if (!item || !title)
        return null
    // AMLL accepts either identifier. Keep the decimal ID separate from the
    // alphanumeric mid used by QQ's web player, including numeric-looking mids.
    const number = item.songid || item.songId || item.id
    const numeric = Number.isSafeInteger(number) ? String(number) : text(number)
    const id = /^[1-9]\d*$/.test(numeric) && Number.isSafeInteger(Number(numeric)) ? numeric : ""
    const key = text(item.mid) || text(item.songmid) || text(item.qqMid)
    const mid = /^[A-Za-z0-9]+$/.test(key) && !/^0+$/.test(key) ? key : ""
    if (!id && !mid)
        return null

    const singers = item.singer || item.singers || item.artists
    const artists = (Array.isArray(singers) ? singers : [singers]).map(entry =>
        text(entry) || text(entry?.name) || text(entry?.title) || text(entry?.singername)).filter(Boolean)
    const album = text(item.album?.name) || text(item.album?.title) || text(item.album?.albumname)
        || text(item.albumname) || text(item.album)
    const seconds = item.interval || item.duration
    const duration = typeof seconds === "number" ? seconds : Number(text(seconds))
    // Details can omit the translated name that matched the player. Never
    // carry it across a different full title, which may identify another edition.
    const name = text(item.name)
    const aliases = title === fallback?.title ? fallback.titles || [] : []
    return { title, titles: name && name !== title ? [name] : aliases,
        artists: artists.length ? artists : fallback?.artists || [], album: album || fallback?.album || "",
        duration: Number.isFinite(duration) && duration > 0 ? duration : fallback?.duration || 0, id, mid }
}

function songs(data) {
    if (!data || (data.subcode !== undefined && !success(data.subcode)))
        return []
    let items
    if (data.request !== undefined) {
        items = result(data)?.body?.item_song
    } else {
        // Older smartbox replies may omit the envelope status.
        if (data.code !== undefined && !success(data.code))
            return []
        items = data.data?.song?.itemlist
    }
    return Array.isArray(items) ? items.map(item => normalize(item)).filter(Boolean) : []
}
