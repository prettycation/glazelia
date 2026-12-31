.pragma library

// Search contract from Folia's packages/lyric-fallback/src/qq. Only the
// public catalogue is queried. Each search asks for the first page.
function searchBody(term) {
    const query = term.trim().slice(0, 60).replace(/[\uD800-\uDBFF]$/, "")
    return {
        comm: { ct: 11, cv: "1003006", format: "json" },
        request: {
            module: "music.search.SearchCgiService",
            method: "DoSearchForQQMusicLite",
            param: {
                query, search_id: String(Date.now()), search_type: 7,
                num_per_page: 20, page_num: 1, page_id: 1,
                highlight: 0, nqc_flag: 0, grp: 1
            }
        }
    }
}

function limited(data) {
    return [data?.code, data?.request?.code, data?.subcode].some(code => code === 2001 || code === "2001")
}

function text(value) {
    return typeof value === "string" ? value.trim() : ""
}

function normalize(item) {
    const title = text(item?.title) || text(item?.name) || text(item?.songname)
    if (!title)
        return null
    // AMLL accepts either identifier. Keep the decimal ID separate from the
    // alphanumeric mid used by QQ's web player, including numeric-looking mids.
    const number = item.songid || item.songId || item.id
    const numeric = Number.isSafeInteger(number) ? String(number) : text(number)
    const id = /^[1-9]\d*$/.test(numeric) ? numeric : ""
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
    // The full title carries the edition. QQ may also supply a plain name.
    const name = text(item.name)
    return { title, titles: name && name !== title ? [name] : [], artists, album,
        duration: Number.isFinite(duration) && duration > 0 ? duration : 0, id, mid }
}

function songs(data) {
    const success = code => code === 0 || code === "0"
    if (!data || (data.subcode !== undefined && !success(data.subcode)))
        return []
    let items
    if (data.request !== undefined) {
        if (!success(data.code) || !success(data.request?.code))
            return []
        items = data.request.data?.body?.item_song
    } else {
        // Older smartbox replies may omit the envelope status.
        if (data.code !== undefined && !success(data.code))
            return []
        items = data.data?.song?.itemlist
    }
    return Array.isArray(items) ? items.map(normalize).filter(Boolean) : []
}
