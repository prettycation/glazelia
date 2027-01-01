.pragma library

// Normalize the player and each catalog into { title, artists, album, duration }.
// Durations here and in NowPlaying are in seconds. Keep catalog IDs as strings.
function list(value) {
    return Array.isArray(value) ? value : []
}

function clean(value) {
    return String(value || "").normalize("NFKC").toLowerCase().replace(/&amp;/g, "&")
        .replace(/[\u200b\ufeff]/g, "").trim()
}

function key(value) {
    return clean(value).replace(/[\s\-–—~〜・·.,:;'’"“”!?、。/\\&()[\]「」『』《》【】]/g, "")
}

function credits(value) {
    return String(value || "").normalize("NFKC").replace(/&amp;/g, "&").trim().replace(/\s+-\s+Topic$/i, "")
        .split(/[/,、;&|×]|\s+(?:feat\.?|ft\.?|featuring|x)\s+/i)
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
    const prefix = /^(.+?)\s+[-–—]\s+(.+)$/.exec(value)
    if (prefix && known(prefix[1]))
        value = prefix[2].trim()
    const suffix = /^(.+?)\s+[/／]\s+(.+)$/.exec(value)
    return suffix && known(suffix[2]) ? suffix[1].trim() : value
}

function albumName(value) {
    const name = String(value || "").trim()
    return /^(?:unknown album|未知专辑|未知專輯)$/i.test(name) ? "" : name
}

function searchTerms(target, artist) {
    const names = (artist || target.artists.join(" ")).trim().replace(/\s+-\s+Topic$/i, "")
    const title = songTitle(target.title, names)
    const first = target.artists[0] || ""
    const full = (title + " " + names).trim()
    const lead = (title + " " + first).trim()
    let album = albumName(target.album)
    if (album.length > 48)
        album = album.replace(/\s*※.*$|\s*(?:歌唱?|アーティスト|Artist)\s*[:：]\s*.+$/i, "").slice(0, 48).trim()
    const terms = new Set()
    if (album && key(album) !== key(title)
        && !target.artists.some(name => key(name) === key(album)))
        terms.add(full + " " + album)
    terms.add(full)
    terms.add(lead)
    const other = translation(title)
    if (first && other.length) {
        terms.add(other[0] + " " + first)
        terms.add(other[1] + " " + first)
    }
    return Array.from(terms)
}

function aliases(entry) {
    return list(entry?.alias).concat(list(entry?.alia), list(entry?.tns), list(entry?.transNames),
        list(entry?.aliases), list(entry?.translatedNames)).filter(value => typeof value === "string")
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
    const tags = clean(title).match(/\b(?:inst(?:rumental)?|off[\s-]*vocal|karaoke|backing track|live|remix|mix|cover|acoustic|demo|unplugged|radio edit|sped up|slowed|tv[\s-]*(?:size|ver)|(?:japanese|chinese|mandarin|cantonese|english|korean|jp|en|cn|kr)\s+ver(?:sion)?)\b|伴奏|[纯純]音[乐樂]|翻唱|[现現][场場]|[日国國粤粵韩韓][语語]版|普通[话話]版|中文版|英文版|カラオケ/g)
    return (tags || []).map(tag => key(tag.replace(/version$/, "ver"))).sort().join("|")
}

function splitTitle(title) {
    return /^(.+?)\s*[(（]([^()（）]+)[)）]\s*$/.exec(title)
}

// Only split a translation in another script. Never discard edition labels.
function translation(title) {
    const match = splitTitle(title)
    if (!match || version(title) || /^(?:feat\.?|ft\.?|featuring)\s/i.test(match[2]))
        return []
    const script = text => /[\u3040-\u30ff]/.test(text) ? "kana" : /[\u3400-\u9fff]/.test(text) ? "han"
        : /[a-z]/i.test(text) ? "latin" : ""
    const left = script(match[1])
    const right = script(match[2])
    return left && right && left !== right ? [match[1].trim(), match[2].trim()] : []
}

function artistNames(name) {
    const match = /^(.+?)\s*\(cv[.:]?\s*([^()]+)\)$/i.exec(clean(name))
    return match ? [match[1], match[2]] : translation(name)
}

// A catalog may combine several singers in one string or attach alternate
// names to one singer. One credit can never stand in for two artists.
function matchArtists(target, artists, allowAliases) {
    const names = []
    const creditsList = typeof artists === "string" ? [artists] : list(artists)
    for (const entry of creditsList) {
        const split = credits(typeof entry === "string" ? entry : entry?.name)
        for (const name of split) {
            const other = allowAliases && split.length === 1 ? aliases(entry).slice(0, 8).concat(artistNames(name)) : []
            names.push({ name: key(name), other: other.map(key).filter(alias => alias.length >= 2) })
        }
    }
    const wanted = target.map(key)
    const used = new Set()
    let lead = false
    for (let i = 0; i < wanted.length; ++i) {
        if (!wanted[i])
            continue
        let index = names.findIndex((entry, j) => !used.has(j) && entry.name === wanted[i])
        if (index < 0 && allowAliases) {
            const variations = artistNames(target[i]).map(key).filter(alias => alias.length >= 2)
            index = names.findIndex((entry, j) => {
                if (used.has(j))
                    return false
                if (variations.includes(entry.name))
                    return true
                // Reject aliases that also name a different credited artist.
                return entry.other.includes(wanted[i])
                    && !names.some((artist, k) => k !== j && entry.other.includes(artist.name))
                    && !wanted.some((artist, k) => k !== i && entry.other.includes(artist))
            })
        }
        if (index >= 0) {
            used.add(index)
            names[index].matched = target[i]
        }
        if (i === 0 && index === 0)
            lead = true
    }
    return { used, names, lead }
}

// A sparse hit without a duration cannot verify a CV alias independently.
// Keep its original credits and use the player's spelling for missing singers.
function completeCredits(earlier, confirmed, target) {
    const wanted = credits(earlier.join("/"))
    const { used, names } = matchArtists(wanted, confirmed, true)
    if (used.size !== wanted.length || used.size === names.length)
        return earlier
    const verified = matchArtists(target, confirmed, true)
    if (verified.used.size !== target.length || verified.used.size !== names.length)
        return earlier
    return wanted.concat(verified.names.filter((_, i) => !used.has(i)).map(entry => entry.matched))
}

function artistScore(target, artists, allowAliases) {
    if (!target.length)
        return 1
    const { used, names, lead } = matchArtists(target, artists, allowAliases)
    if (used.size === target.length && used.size === names.length)
        return 1
    // A shared guest alone is weak evidence, even on the same compilation.
    return lead && used.size === Math.min(target.length, names.length)
        ? Math.max(0.7, used.size / Math.max(target.length, names.length)) : 0
}

// SMTC carries no recording ID. A usable fallback and a match strong enough
// to replace a displayed lyric have different evidence requirements.
function assess(target, song) {
    const edition = version(target.title)
    if (!song?.title || !key(target.title) || edition !== version(song.title))
        return null
    const gap = target.duration > 0 && song.duration > 0
        ? Math.abs(Math.round(target.duration * 1000) - Math.round(song.duration * 1000)) : Infinity
    if (gap !== Infinity && gap > 5000)
        return null
    const close = gap <= 3000
    const hasArtist = target.artists.length > 0
    const album = albumName(target.album)
    const release = albumName(song.album)
    const sameAlbum = !!key(album) && (key(album) === key(release)
        || (close && list(song.albums).some(value => key(value) === key(album))))
    const albumMatch = sameAlbum ? 1 : similarity(album, release)
    const exact = key(target.title) === key(song.title)
    if (!hasArtist && (!exact || !(albumMatch >= 0.65 || close)))
        return null

    let sameTitle = exact
    let aliasOnly = false
    const left = !exact && !edition && splitTitle(target.title)
    const right = left && splitTitle(song.title)
    if (right && key(left[2]) !== key(right[2])) {
        // A shared base can hide distinct recordings. Only a full catalog
        // alias or a reversed translation pair can explain different suffixes.
        if (!hasArtist || !close)
            return null
        const reversed = key(left[1]) === key(right[2]) && key(left[2]) === key(right[1])
            && translation(target.title).length > 0 && translation(song.title).length > 0
        if (!reversed && !list(song.titles).some(value => key(value) === key(target.title)))
            return null
        sameTitle = true
        aliasOnly = true
    } else if (!exact && !edition && hasArtist && close) {
        const targetNames = translation(target.title)
        const other = translation(song.title)
        const main = key(targetNames[0] || target.title)
        const candidate = key(other[0] || song.title)
        sameTitle = main === candidate
            || (main.length >= 2 && list(song.titles).concat(other).some(value => key(value) === main))
            || (candidate.length >= 2 && key(targetNames[1]) === candidate)
        aliasOnly = sameTitle && main !== candidate
    }
    const titleMatch = sameTitle ? 1 : similarity(target.title, song.title)
    if (titleMatch < 0.65 || (!sameTitle && edition))
        return null
    const direct = artistScore(target.artists, song.artists, false)
    // If both the title and artist depend on aliases, require a tighter time match.
    const artist = direct < 1 && close && sameTitle && (!aliasOnly || gap <= 1000)
        ? Math.max(direct, artistScore(target.artists, song.artists, true)) : direct
    if (!artist)
        return null

    // QQ smartbox can omit both album and duration.
    const missingAlbum = !release && hasArtist && artist === 1 && exact
    const albumScore = !album ? 1 : Math.max(albumMatch, missingAlbum || (hasArtist && close) ? 0.5 : 0)
    const time = gap === Infinity ? 0.9 : gap <= 1000 ? 1 : close ? 0.95 : 0.75
    const score = Math.round((45 * titleMatch + 25 * artist + 30 * albumScore) * time)
    const confident = hasArtist && artist === 1 && sameTitle && (close || (gap === Infinity && exact))
        && (!album || !release || sameAlbum || (gap <= 1000 && exact && direct === 1))
    return { song, score, confident, exact, gap }
}

function eligible(target, song) {
    const result = assess(target, song)
    return result && result.score >= 75 ? result : null
}

function confident(target, song) {
    return eligible(target, song)?.confident === true
}

// Cache just the evidence used by assess(), never access keys or lyric payloads.
function recording(song) {
    const { title, titles, artists, album, albums, duration } = song
    return { title, titles, artists, album, albums, duration }
}

// Linked records constrain the same lyric. A rejected record rules it out,
// and a tentative one limits every download of that upload to fallback use.
function confidence(target, recordings) {
    let trusted = true
    for (const song of recordings) {
        const match = eligible(target, song)
        if (!match)
            return null
        trusted = trusted && match.confident
    }
    return trusted
}

function rank(target, songs) {
    const ranked = list(songs).map(song => eligible(target, song))
        .filter(Boolean)
        .sort((a, b) => Number(b.confident) - Number(a.confident)
            || b.score - a.score || Number(b.exact) - Number(a.exact) || a.gap - b.gap)
    // A short title and a rounded length can still identify several recordings.
    if (!target.artists.length && !albumName(target.album) && ranked.length > 1 && ranked[0].score === ranked[1].score)
        return []
    return ranked.map(item => item.song)
}

// Broaden the lookup only. The recording check below always uses the full title.
function amllQueries(target) {
    const title = target.title.trim()
    const lead = target.artists[0]
    if (!key(title) || !key(lead))
        return []
    const base = title.replace(/(?:\s*[(\[（【][^)\]）】]*[)\]）】])+\s*$/, "").trim() || title
    const artist = "&artistName=" + encodeURIComponent(lead)
    const query = "musicName=" + encodeURIComponent(base)
    const terms = [query + artist, query]
    if (base !== title)
        terms.unshift("musicName=" + encodeURIComponent(title) + artist)
    return terms
}

function amllEntries(target, items) {
    const entries = []
    const names = values => list(values).filter(value => typeof value === "string" && key(value))
    for (const item of list(items)) {
        const titles = names(item?.musicNames)
        const artists = names(item?.artistNames)
        if (!titles.length || !artists.length)
            continue
        const ids = []
        const keys = new Set()
        for (const field of ["ncmMusicId", "qqMusicId"]) {
            for (const raw of list(item[field + "s"])) {
                if (typeof raw !== "string" && !Number.isSafeInteger(raw))
                    continue
                const id = String(raw).trim()
                const valid = field === "ncmMusicId" ? /^\d+$/ : /^[A-Za-z0-9]+$/
                const tag = field + ":" + id
                if (!valid.test(id) || /^0+$/.test(id) || keys.has(tag))
                    continue
                ids.push({ field, id })
                keys.add(tag)
            }
        }
        if (!ids.length)
            continue
        const albums = names(item.albumNames)
        const title = titles.find(name => key(name) === key(target.title)) || titles[0]
        const album = albums.find(name => key(name) === key(target.album)) || albums[0]
        const entry = { title, album, artists, field: ids[0].field, id: ids[0].id, ids }
        if (titles.some(name => version(name) && version(name) !== version(target.title))
                || !matchesAmll(target, entry))
            continue
        // Keep the first upload's download order. A later upload can also
        // bridge two previously independent groups through secondary IDs.
        const overlaps = entries.filter(other => other.linkedIds.some(id => keys.has(id)))
        for (const other of overlaps)
            other.linkedIds.forEach(id => keys.add(id))
        if (!overlaps.length)
            entries.push(entry)
        else
            for (const duplicate of overlaps.slice(1))
                entries.splice(entries.indexOf(duplicate), 1)
        const first = overlaps[0] || entry
        first.linkedIds = Array.from(keys)
    }
    return entries
}

// AMLL lists alternate spellings and credits without a duration. Require an
// exact title/version and all credited artists. The release only breaks ties.
function matchesAmll(target, entry) {
    if (!target.artists.length || !key(target.title) || !entry?.id
            || key(target.title) !== key(entry.title) || version(target.title) !== version(entry.title))
        return false
    const artists = list(entry.artists)
    return artistScore(target.artists, artists, false) === 1
        || artists.some(credit => artistScore(target.artists, [credit], false) === 1)
}

function amll(target, entries) {
    let best = null
    let high = 0
    for (const entry of entries) {
        if (!matchesAmll(target, entry))
            continue
        const value = 1 + similarity(albumName(target.album), entry.album)
        if (value > high) {
            best = entry
            high = value
        }
    }
    return best
}
