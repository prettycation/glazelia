.pragma library

// Normalize the player and each catalog into { title, artists, album, duration }.
// Durations here and in NowPlaying are in seconds. Keep catalog IDs as strings.
function list(value) {
    return Array.isArray(value) ? value : []
}

function clean(value) {
    return String(value || "").normalize("NFKC").toLowerCase().replace(/&amp;/g, "&").trim()
}

function key(value) {
    return clean(value).replace(/[\s\-–—・·.,:;'’"!?、/\\&()[\]「」『』《》]/g, "")
}

function credits(value) {
    return String(value || "").normalize("NFKC").replace(/&amp;/g, "&").replace(/\s+-\s+Topic$/i, "")
        .split(/[/,、;&|]|\s+(?:feat\.?|ft\.?|featuring|×)\s+/i)
        .map(part => part.trim()).filter(Boolean)
}

// Some players put a known artist on one side of the title. Keep the
// original title for the local filename and cache key.
function songTitle(title, artist) {
    const names = credits(artist).map(key).filter(Boolean)
    const known = value => {
        const parts = credits(value)
        return parts.length && parts.every(part => names.includes(key(part)))
    }
    let value = title.trim()
    const prefix = /^(.+?)\s+-\s+(.+)$/.exec(value)
    if (prefix && known(prefix[1]))
        value = prefix[2].trim()
    const suffix = /^(.+?)\s+\/\s+(.+)$/.exec(value)
    return suffix && known(suffix[2]) ? suffix[1].trim() : value
}

function searchTerms(target, artist) {
    const full = (target.title + " " + artist.trim()).trim()
    const lead = (target.title + " " + (target.artists[0] || "")).trim()
    let album = (target.album || "").trim()
    if (album.length > 48)
        album = album.replace(/\s*※.*$|\s*(?:歌唱?|アーティスト|Artist)\s*[:：]\s*.+$/i, "").slice(0, 48).trim()
    const terms = new Set()
    if (album && !/^unknown album$/i.test(album) && key(album) !== key(target.title)
        && !target.artists.some(name => key(name) === key(album)))
        terms.add(full + " " + album)
    terms.add(full)
    terms.add(lead)
    return Array.from(terms)
}

function aliases(entry) {
    return list(entry?.alias).concat(list(entry?.alia), list(entry?.tns), list(entry?.transNames))
}

function netease(song) {
    const album = song.al || song.album
    return {
        id: String(song.id || ""), title: song.name, titles: aliases(song),
        artists: list(song.ar || song.artists), album: album?.name, albums: aliases(album),
        duration: Number(song.dt || song.duration) / 1000
    }
}

function parts(name) {
    const result = new Set()
    const chars = Array.from(name)
    if (chars.length === 1)
        result.add(name)
    for (let i = 1; i < chars.length; ++i)
        result.add(chars[i - 1] + chars[i])
    return result
}

function similarity(left, right) {
    const a = key(left)
    const b = key(right)
    if (!a || !b)
        return 0
    if (a === b)
        return 1
    const x = parts(a)
    const y = parts(b)
    let shared = 0
    for (const part of x) {
        if (y.has(part))
            ++shared
    }
    return Math.min(a.length, b.length) / Math.max(a.length, b.length)
        * shared / (x.size + y.size - shared)
}

function version(title) {
    const tags = clean(title).match(/\b(?:inst(?:rumental)?|off[\s-]*vocal|karaoke|live|remix|cover|acoustic|tv[\s-]*size|(?:japanese|chinese|english|korean|jp|en|cn|kr)\s+ver(?:sion)?)\b|伴奏|纯音乐|翻唱|现场版|日语版|中文版|英文版/g)
    return (tags || []).sort().join("|")
}

function alsoKnownAs(value) {
    const match = /^(.+?)\s*\((?:cv[.:]?\s*)?([^()]+)\)$/i.exec(clean(value))
    return match ? [match[1], match[2]] : []
}

function artistScore(target, artists, allowAliases) {
    if (!target.length)
        return 1
    // A slash or ampersand can also be part of a single catalog name.
    const whole = list(artists).map(entry => typeof entry === "string" ? entry : entry?.name).join("")
    if (key(whole) && key(whole) === key(target.join("")))
        return 1
    const names = list(artists).map(entry => {
        const name = typeof entry === "string" ? entry : entry?.name
        const keys = [key(name)]
        if (allowAliases) {
            for (const alias of aliases(entry).concat(alsoKnownAs(name))) {
                if (key(alias).length >= 2)
                    keys.push(key(alias))
            }
        }
        return keys
    })
    if (!names.length)
        return 0
    let count = 0
    let lead = false
    for (let i = 0; i < target.length; ++i) {
        const variations = allowAliases ? alsoKnownAs(target[i]) : []
        const matches = [target[i]].concat(variations).map(key).filter(Boolean)
        const index = names.findIndex(group => matches.some(name => group.includes(name)))
        if (index >= 0)
            ++count
        if (i === 0 && index === 0)
            lead = true
    }
    return Math.max(lead ? 0.7 : 0, count / Math.max(target.length, names.length))
}

// Folia's weighting and duration bands. SMTC has no song ID, so never rely on
// a title alone. Read translated titles and aliases only for a matching duration.
function score(target, song) {
    if (!song.title || version(target.title) !== version(song.title))
        return 0
    const gap = target.duration > 0 && song.duration > 0
        ? Math.abs(Math.round(target.duration * 1000) - Math.round(song.duration * 1000)) : Infinity
    const close = gap <= 3000
    const hasArtist = target.artists.length > 0
    const album = /^unknown album$/i.test(target.album) ? "" : target.album
    const albumMatch = album && close && list(song.albums).some(value => key(value) === key(album))
        ? 1 : similarity(album, song.album)
    if (!hasArtist && !(albumMatch >= 0.65 || close))
        return 0
    let titleMatch = similarity(target.title, song.title)
    let aliasOnly = false
    if (hasArtist && close && titleMatch < 1 && key(target.title).length >= 2
        && list(song.titles).some(value => key(value) === key(target.title))) {
        aliasOnly = titleMatch < 0.65
        titleMatch = 1
    }
    if (titleMatch < 0.65 || (!hasArtist && key(target.title) !== key(song.title)))
        return 0
    const artist = artistScore(target.artists, song.artists, close && (!aliasOnly || gap <= 1000))
    if (artist < 0.5)
        return 0
    // Some listings (notably QQ smartbox) omit both album and duration.
    const missingAlbum = !song.album && hasArtist && artist === 1 && key(target.title) === key(song.title)
    const release = !album ? 1 : Math.max(albumMatch, missingAlbum || (hasArtist && close) ? 0.5 : 0)
    const time = gap === Infinity ? 0.9 : gap <= 1000 ? 1 : gap <= 3000 ? 0.95
        : gap <= 5000 ? 0.75 : gap <= 10000 ? 0.35 : 0.1
    return Math.round((45 * titleMatch + 25 * artist + 30 * release) * time)
}

function rank(target, songs) {
    const ranked = list(songs).filter(Boolean).map(song => ({ song, score: score(target, song) }))
        .filter(item => item.score >= 75)
        .sort((a, b) => b.score - a.score
            || Number(key(target.title) === key(b.song.title)) - Number(key(target.title) === key(a.song.title))
            || Math.abs(target.duration - a.song.duration) - Math.abs(target.duration - b.song.duration))
    // A short title and a rounded length can still identify several recordings.
    if (!target.artists.length && !target.album && ranked.length > 1 && ranked[0].score === ranked[1].score)
        return []
    return ranked.map(item => item.song)
}

// AMLL lists alternate spellings and credits without a duration. Require an
// exact title/version and a matching artist. The release only breaks ties.
function amll(target, entries) {
    if (!target.artists.length || !key(target.title))
        return null
    let best = null
    let high = 0
    for (const entry of entries) {
        if (!entry?.id || key(target.title) !== key(entry.title) || version(target.title) !== version(entry.title))
            continue
        let artists = artistScore(target.artists, entry.artists, false)
        for (const credit of entry.artists)
            artists = Math.max(artists, artistScore(target.artists, credits(credit), false))
        if (artists < 0.5)
            continue
        const value = 25 * artists + 30 * similarity(target.album, entry.album)
        if (value > high) {
            best = entry
            high = value
        }
    }
    return best
}
