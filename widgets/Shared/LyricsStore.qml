pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb
import "LyricsMatch.js" as Match
import "LyricsTtml.js" as Ttml
import "LyricsTiming.js" as Timing

QtObject {
    id: store

    readonly property bool enabled: MediaStore.lyricsActive
    readonly property string title: MediaStore.player.available ? MediaStore.player.title : ""
    readonly property string artist: MediaStore.player.artist
    readonly property string album: MediaStore.player.albumTitle
    readonly property real duration: MediaStore.player.duration
    readonly property string trackKey: MediaStore.trackKey
    readonly property string track: title ? [artist, title].filter(part => part).join(" - ") : ""
    property bool fetchOnline: true
    property bool readLxCache: true
    property string lyricsDirectory: "%LOCALAPPDATA%\\YASB\\lyrics"
    property var lines: []
    property string plainLyrics: ""
    property var translationLines: []
    property var romanizationLines: []
    property bool lookupPending: false
    property bool waitingForPlayback: false
    readonly property bool playing: MediaStore.player.playing
    property bool retryLocalCache: false
    property var request: null
    property var cache: new Map()
    property var pendingHandler: null
    readonly property string neteaseApi: (Environment.value("GLAZELIA_NETEASE_API") || "").trim().replace(/\/+$/, "")
    readonly property var target: ({ title: Match.songTitle(title, artist), artists: Match.credits(artist), album, duration })
    readonly property string leadArtist: target.artists[0] || ""
    readonly property string query: encodeURIComponent((target.title + " " + leadArtist).trim())
    readonly property string state: lookupPending ? "loading" : dashboardLines.length ? "ready" : "none"
    readonly property var onsetModel: Timing.parseModel(Environment.value("GLAZELIA_LYRICS_MODEL"))
    readonly property var displayLines: Timing.prepare(lines, romanizationLines, duration, onsetModel)
    readonly property var dashboardLines: displayLines.length ? displayLines.map(line => {
        let words = ""
        const marks = []
        for (const unit of line.units) {
            marks.push({ time: line.at + unit.start, offset: words.length })
            words += unit.text
        }
        const shift = words.length - words.replace(/^\s+/, "").length
        for (const mark of marks)
            mark.offset = Math.max(0, Math.min(line.words.length, mark.offset - shift))
        return { time: line.at, text: line.words, marks }
    }) : plainLyrics ? plainLyrics.split("\n").map(text => ({ time: -1, text: text.trim(), marks: [] })) : []

    onTrackKeyChanged: scheduleRefresh()
    onPlayingChanged: if (playing && waitingForPlayback) scheduleRefresh()
    onEnabledChanged: {
        if (enabled && readLxCache)
            RuntimeStore.check()
        scheduleRefresh()
    }
    onFetchOnlineChanged: { cache.clear(); scheduleRefresh() }
    onReadLxCacheChanged: { cache.clear(); if (enabled && readLxCache) RuntimeStore.check(); scheduleRefresh() }
    Component.onCompleted: if (enabled) { RuntimeStore.check(); scheduleRefresh() }
    Component.onDestruction: { refreshTimer.stop(); cancel() }

    function scheduleRefresh() {
        cancel()
        clearLyrics()
        lookupPending = enabled && !!trackKey
        refreshTimer.restart()
    }
    readonly property Timer refreshTimer: Timer {
        interval: 0
        onTriggered: store.refresh()
    }

    function cancel() {
        waitingForPlayback = false
        lookup.stop()
        localCache.trackKey = ""
        if (localCache.running)
            localCache.kill()
        timeout.stop()
        pendingHandler = null
        if (request) {
            const previous = request
            request = null
            previous.abort()
        }
    }

    function parseLrc(text: string): var {
        const offset = Number(text.match(/^\[offset:\s*([+-]?\d+)\]/im)?.[1] ?? 0) / 1000
        const result = []
        for (const row of text.split(/\r?\n/)) {
            const tags = /^((?:\s*\[\d+:\d+(?:[.:]\d+)?\])+)(.*)$/.exec(row)
            if (!tags)
                continue
            const times = /\[(\d+):(\d+(?:[.:]\d+)?)\]/g
            const unitPattern = /<(\d+),(\d+)(?:,\d+)?>([^<]*)/g
            const timedUnits = []
            let partialTiming = false
            let openEnd = false
            let chunk
            while ((chunk = unitPattern.exec(tags[2])) !== null) {
                if (!timedUnits.length && tags[2].slice(0, chunk.index).trim())
                    partialTiming = true
                timedUnits.push({
                    text: chunk[3],
                    start: Number(chunk[1]) / 1000,
                    end: (Number(chunk[1]) + Number(chunk[2])) / 1000
                })
            }
            const firstStamp = /\[(\d+):(\d+(?:[.:]\d+)?)\]/.exec(tags[1])
            const lineStart = Number(firstStamp[1]) * 60 + Number(firstStamp[2].replace(":", "."))
            const enhancedUnits = []
            if (!timedUnits.length) {
                const inlineStamps = /<(\d+):(\d+(?:[.:]\d+)?)>([^<]*)/g
                while ((chunk = inlineStamps.exec(tags[2])) !== null) {
                    const start = Number(chunk[1]) * 60 + Number(chunk[2].replace(":", ".")) - lineStart
                    if (!enhancedUnits.length && chunk.index > 0) {
                        const prefix = tags[2].slice(0, chunk.index)
                        if (prefix.trim())
                            enhancedUnits.push({ text: prefix, start: Math.min(0, start), end: start })
                    }
                    const previous = enhancedUnits[enhancedUnits.length - 1]
                    if (previous)
                        previous.end = Math.max(previous.start, start)
                    // A later stamp closes the previous token. The last 350 ms may be provisional.
                    openEnd = chunk[3].length > 0
                    if (openEnd)
                        enhancedUnits.push({ text: chunk[3], start, end: start + 0.35 })
                }
            }
            // LDDC's square-bracket export places the end marker after each token.
            const endMarkers = /\[(\d+):(\d+(?:[.:]\d+)?)\]/g
            let bracketTimed = false
            if (!timedUnits.length && !enhancedUnits.length) {
                let cursor = 0
                let start = 0
                while ((chunk = endMarkers.exec(tags[2])) !== null) {
                    const end = Number(chunk[1]) * 60 + Number(chunk[2].replace(":", ".")) - lineStart
                    const text = tags[2].slice(cursor, chunk.index)
                    if (end < start)
                        continue
                    if (text.length)
                        enhancedUnits.push({ text, start, end })
                    bracketTimed = true
                    cursor = endMarkers.lastIndex
                    start = end
                }
                if (bracketTimed && tags[2].slice(cursor).trim()) {
                    openEnd = true
                    enhancedUnits.push({ text: tags[2].slice(cursor), start, end: start + .35 })
                }
            }
            const words = timedUnits.length
                ? timedUnits.map(unit => unit.text).join("").trim()
                : tags[2].replace(/<\d+:\d+(?:[.:]\d+)?>/g, "").replace(bracketTimed ? endMarkers : /$^/, "").trim()
            let stamp
            while ((stamp = times.exec(tags[1])) !== null) {
                const at = Number(stamp[1]) * 60 + Number(stamp[2].replace(":", ".")) + offset
                const line = { at, words, timedUnits, characterUnits: enhancedUnits }
                if (openEnd && enhancedUnits.length === 1)
                    line.openEnd = true
                if (partialTiming && timedUnits.length === 1)
                    line.partialTiming = true
                result.push(line)
                if (bracketTimed)
                    break
            }
        }
        return sortedLines(result)
    }

    function sortedLines(result: var): var {
        // LDDC can export the original and a translation at the same timestamp.
        // Display the version with finer timing when only one line can lead the animation.
        result.sort((a, b) => a.at - b.at
            || (b.timedUnits.length || b.characterUnits.length) - (a.timedUnits.length || a.characterUnits.length))
        const unique = result.filter((line, index) => !index || line.at !== result[index - 1].at)
        for (let index = 0; index + 1 < unique.length; index++)
            unique[index].span = unique[index + 1].at - unique[index].at
        return unique
    }

    function clearLyrics() {
        lines = []
        plainLyrics = ""
        translationLines = []
        romanizationLines = []
    }

    function refresh() {
        cancel()
        lookupPending = true
        clearLyrics()
        retryLocalCache = true
        if (!enabled || !track) {
            lookupPending = false
            return
        }
        const path = lyricsDirectory + "\\" + track.replace(/[<>:"/\\|?*]/g, "_") + ".lrc"
        if (FileStore.exists(path)) {
            lines = parseLrc(FileStore.read(path))
            if (lines.some(line => line.words.length > 0)) {
                lookupPending = false
                return
            }
            lines = []
        }
        if (cache.has(trackKey) && (cache.get(trackKey).lines.length || cache.get(trackKey).plain || Date.now() - cache.get(trackKey).at < 60000)) {
            const cached = cache.get(trackKey)
            lines = cached.lines
            plainLyrics = cached.plain
            translationLines = cached.translation
            romanizationLines = cached.romanization
            lookupPending = false
        } else if (readLxCache || fetchOnline) {
            lookup.restart()
        } else {
            lookupPending = false
        }
    }

    function unescapeText(text: string): string {
        return text.replace(/&#(\d+);/g, (_, code) => String.fromCharCode(Number(code)))
            .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&apos;|&#39;/g, "'")
    }

    function finish(found: var) {
        lines = found
        lookupPending = false
        if (enabled && trackKey) {
            if (cache.size >= 48)
                cache.delete(cache.keys().next().value)
            cache.set(trackKey, { lines: found, plain: plainLyrics, at: Date.now(),
                translation: translationLines, romanization: romanizationLines })
        }
    }

    function readJson(url: string, handler: var, referer = "") {
        const xhr = new XMLHttpRequest()
        request = xhr
        xhr.open("GET", url)
        if (referer)
            xhr.setRequestHeader("Referer", referer)
        if (url.startsWith("https://lrclib.net/"))
            xhr.setRequestHeader("Lrclib-Client", "Glazelia (https://github.com/prettycation/glazelia)")
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE && store.request === xhr)
                store.readResponse(xhr, handler)
        }
        pendingHandler = handler
        timeout.restart()
        xhr.send()
    }

    function readResponse(xhr: var, handler: var) {
        timeout.stop()
        request = null
        pendingHandler = null
        let result = null
        if (xhr.status === 200) {
            try {
                result = JSON.parse(xhr.responseText)
            } catch (error) {
                result = null
            }
        }
        handler(result)
    }

    function parseYrc(text: string): var {
        const found = []
        for (const row of text.split(/\r?\n/)) {
            const header = /^\s*\[(\d+),(\d+)\]/.exec(row)
            if (!header)
                continue
            const at = Number(header[1])
            // YRC token timestamps are absolute milliseconds. Our views use
            // seconds relative to the row, including spaces between tokens.
            const tokens = /\((\d+),(\d+),\d+\)([\s\S]*?)(?=\(\d+,\d+,\d+\)|$)/g
            const timedUnits = []
            let partialTiming = false
            let token
            while ((token = tokens.exec(row)) !== null) {
                if (!timedUnits.length && row.slice(header[0].length, token.index).trim())
                    partialTiming = true
                const start = (Number(token[1]) - at) / 1000
                if (token[3] && start >= 0)
                    timedUnits.push({ text: token[3], start, end: start + Number(token[2]) / 1000 })
            }
            const words = timedUnits.map(unit => unit.text).join("").trim()
            if (words) {
                const line = { at: at / 1000, words, timedUnits, characterUnits: [] }
                if (timedUnits.length === 1) {
                    if (partialTiming)
                        line.partialTiming = true
                    const duration = Number(header[2]) / 1000
                    if (duration > 0 && duration < timedUnits[0].end)
                        line.cueDuration = duration
                }
                found.push(line)
            }
        }
        return sortedLines(found)
    }

    function lyricText(branch: var): string {
        const value = typeof branch === "string" ? branch : branch?.lyric
        return typeof value === "string" ? value : ""
    }

    function auxiliaryTrack(preferred: string, fallback: string): var {
        if (preferred) {
            const timed = parseYrc(preferred)
            if (timed.length)
                return timed
            const regular = parseLrc(preferred)
            if (regular.some(row => row.words))
                return regular
        }
        return parseLrc(fallback)
    }

    function neteaseTracks(response: var): var {
        const body = response?.lrc || response?.yrc ? response : response?.data || response
        const main = body?.lrc
        const text = lyricText(main) || lyricText(body?.lyric) || lyricText(body?.lyrics)
        const notice = text.replace(/\[[^\]]*\]|<[\d:.,]+>|\(\d+,\d+,\d+\)|[\s,，。!！.]/g, "")
        if ([response, body, main, body?.yrc, main?.yrc, body?.ytlrc, body?.tlyric].some(track => track?.pureMusic === true)
            || /^(?:此歌曲为没有填词的)?[纯純]音[乐樂]敬?[请請][您你]?欣[赏賞]$/.test(notice))
            return { pure: true }
        if (!body || body.uncollected || body.nolyric)
            return null
        const yrc = parseYrc(lyricText(body.yrc) || lyricText(main?.yrc))
        const found = yrc.length ? yrc : parseLrc(text)
        if (!found.some(row => row.words))
            return null
        const translated = lyricText(body.ytlrc) || lyricText(main?.ytlrc)
        const romanized = lyricText(body.yromalrc) || lyricText(main?.yromalrc)
        return { lines: found,
            translation: auxiliaryTrack(translated, lyricText(body.tlyric) || lyricText(main?.tlyric)),
            romanization: auxiliaryTrack(romanized, lyricText(body.romalrc) || lyricText(main?.romalrc)) }
    }

    function wordTimed(found: var): bool {
        return found.some(line => line.timedUnits?.length || line.characterUnits?.length)
    }

    function searchNetease() {
        // Windows can keep a paused session selected after the player exits.
        // Allow local lyrics, but defer a new remote lookup until playback.
        if (!playing) {
            waitingForPlayback = true
            lookupPending = false
            return
        }
        if (!leadArtist && !album && !(duration > 0)) {
            finish([])
            return
        }
        const api = /^https?:\/\/[^?#]+$/i.test(neteaseApi) ? neteaseApi : ""
        lookupNetease(Match.searchTerms(target, artist), api)
    }

    function lookupNetease(terms: var, api: string, index = 0) {
        const url = api ? api + "/cloudsearch?type=1&limit=12&keywords="
            : "https://music.163.com/api/cloudsearch/pc?type=1&limit=12&s="
        readJson(url + encodeURIComponent(terms[index]), data => {
            const results = Match.list(data?.result?.songs || data?.data?.result?.songs)
            const songs = results.filter(song => song?.id).map(Match.netease).filter(song => /^\d+$/.test(song.id))
            const ranked = Match.rank(store.target, songs)
            if (ranked.length) {
                const ids = Array.from(new Set(ranked.map(song => song.id))).slice(0, 2)
                store.tryNetease(ids, api)
            } else if (index + 1 < terms.length && (data?.result || data?.data?.result)) {
                store.lookupNetease(terms, api, index + 1)
            } else if (api) {
                store.lookupNetease(terms, "")
            } else {
                store.searchQQ()
            }
        }, api ? "" : "https://music.163.com/")
    }

    function tryNetease(ids: var, api: string) {
        const id = ids[0]
        const urls = [
            "https://music.163.com/api/song/lyric/v1?id=" + id + "&lv=-1&kv=-1&tv=-1&rv=-1&yv=1",
            "https://music.163.com/api/song/lyric?lv=1&id=" + id
        ]
        if (api)
            urls.unshift(api + "/lyric/new?id=" + id)
        function attempt() {
            const url = urls.shift()
            store.readJson(url, data => {
                const result = store.neteaseTracks(data)
                if (result?.pure) {
                    store.finish([])
                } else if (result?.lines) {
                    store.translationLines = result.translation
                    store.romanizationLines = result.romanization
                    if (store.wordTimed(result.lines)) {
                        store.finish(result.lines)
                        return
                    }
                    store.lines = result.lines
                    store.lookupPending = false
                    store.readAmll("ncmMusicId", id, () => store.searchAmll(id))
                } else if (urls.length) {
                    attempt()
                } else {
                    store.readAmll("ncmMusicId", id, () => {
                        if (store.lines.length)
                            store.searchAmll(id)
                        else if (ids.length > 1)
                            store.tryNetease(ids.slice(1), api)
                        else
                            store.searchQQ()
                    })
                }
            }, url.startsWith("https://music.163.com/") ? "https://music.163.com/" : "")
        }
        attempt()
    }

    // An ID lookup is exact. Search by metadata only when the catalog has no
    // entry for it. A missing or malformed upgrade must never erase usable rows.
    function readAmll(field: string, id: string, next: var, searched = false) {
        readJson("https://api.amll.dev/v1/lyrics/get?" + field + "=" + encodeURIComponent(id), data => {
            const ttml = data?.status === 200 ? data.data?.lyrics : ""
            const found = typeof ttml === "string" ? store.sortedLines(Ttml.parseTtml(ttml)) : []
            if (Ttml.fits(found, store.duration, searched, store.lines)) {
                if (store.wordTimed(found)) {
                    store.finish(found)
                    return
                }
                if (!store.lines.length) {
                    store.lines = found
                    store.lookupPending = false
                }
            }
            next()
        })
    }

    function searchAmll(excludedId: string) {
        if (!leadArtist) {
            finish(lines)
            return
        }
        const params = "musicName=" + encodeURIComponent(target.title) + "&artistName=" + encodeURIComponent(leadArtist)
        readJson("https://api.amll.dev/v1/lyrics/search?" + params + "&pageSize=12", data => {
            const entries = Match.list(data?.data?.items).filter(Boolean).map(item => {
                const ncm = Match.list(item.ncmMusicIds).map(String)
                const qq = Match.list(item.qqMusicIds).map(String)
                const names = Match.list(item.musicNames)
                const albums = Match.list(item.albumNames)
                return { id: ncm[0] || qq[0], field: ncm.length ? "ncmMusicId" : "qqMusicId",
                    skip: !!excludedId && ncm.includes(excludedId),
                    title: names.find(name => Match.key(name) === Match.key(store.target.title)) || names[0],
                    album: albums.find(name => Match.key(name) === Match.key(store.album)) || albums[0],
                    artists: Match.list(item.artistNames) }
            })
            const match = Match.amll(store.target, entries.filter(item => !item.skip))
            const done = () => store.lines.length ? store.finish(store.lines) : store.searchLrclib()
            if (match)
                store.readAmll(match.field, match.id, done, true)
            else
                done()
        })
    }

    function searchQQ() {
        if (!leadArtist) {
            searchLrclib()
            return
        }
        const referer = "https://y.qq.com/portal/player.html"
        readJson("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=" + query, data => {
            const songs = Match.list(data?.data?.song?.itemlist).filter(song => song?.mid).map(song => ({
                title: song.name, artists: Match.credits(song.singer), album: song.albumname || song.album,
                duration: Number(song.interval), mid: String(song.mid), id: String(song.id || "")
            }))
            const match = Match.rank(store.target, songs)[0]
            if (!match) {
                store.searchAmll("")
                return
            }
            store.readJson("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?format=json&nobase64=1&songmid="
                + encodeURIComponent(match.mid), lyric => {
                    let text = store.unescapeText(store.lyricText(lyric))
                    if (text && !text.includes("[")) {
                        try { text = Qt.atob(text) } catch (error) { text = "" }
                    }
                    const found = store.parseLrc(text)
                    if (found.some(line => line.words)) {
                        if (store.wordTimed(found)) {
                            store.finish(found)
                            return
                        }
                        store.lines = found
                        store.lookupPending = false
                    }
                    store.readAmll("qqMusicId", match.mid, () => {
                        if (match.id !== match.mid && /^\d+$/.test(match.id))
                            store.readAmll("qqMusicId", match.id, () => store.searchAmll(""))
                        else
                            store.searchAmll("")
                    })
                }, referer)
        }, referer)
    }

    function searchLrclib() {
        const params = "track_name=" + encodeURIComponent(target.title) + "&artist_name=" + encodeURIComponent(leadArtist)
        readJson("https://lrclib.net/api/search?" + params, data => {
            const songs = Match.list(data).filter(Boolean).map(item => ({
                title: item.trackName, artists: Match.credits(item.artistName), album: item.albumName,
                duration: Number(item.duration), synced: item.syncedLyrics, plain: item.plainLyrics
            }))
            const ranked = Match.rank(store.target, songs)
            for (const result of ranked) {
                const found = store.parseLrc(store.lyricText(result.synced))
                if (found.some(line => line.words)) {
                    store.finish(found)
                    return
                }
            }
            store.plainLyrics = ranked.find(result => typeof result.plain === "string" && result.plain.trim())?.plain.trim() || ""
            if (store.leadArtist)
                store.searchKuwo()
            else
                store.finish([])
        })
    }

    function searchKuwo() {
        readJson("https://search.kuwo.cn/r.s?ft=music&itemset=web_2013&rformat=json&encoding=utf8&pn=0&rn=12&all="
            + query, data => {
            const songs = Match.list(data?.abslist).filter(Boolean).map(song => ({
                title: song.SONGNAME, artists: Match.credits(song.ARTIST), album: song.ALBUM,
                duration: Number(song.DURATION), id: /^MUSIC_(\d+)$/.exec(song.MUSICRID || "")?.[1]
            }))
            const match = Match.rank(store.target, songs.filter(song => song.id))[0]
            if (!match) {
                store.finish([])
                return
            }
            store.readJson("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=" + match.id, lyric => {
                const found = Match.list(lyric?.data?.lrclist).filter(Boolean).map(line => ({
                    at: Number(line.time), words: store.unescapeText(String(line.lineLyric || "")).trim(),
                    timedUnits: [], characterUnits: []
                })).filter(line => Number.isFinite(line.at))
                store.finish(found.some(line => line.words.trim()) ? store.sortedLines(found) : [])
            })
        })
    }

    function resolveCache(text: string, romanization: string) {
        const found = parseLrc(text)
        if (found.some(line => line.words.length > 0)) {
            romanizationLines = parseLrc(romanization)
            finish(found)
        } else if (retryLocalCache) {
            // Session metadata can arrive before LX has written the new track's lyric to its cache.
            retryLocalCache = false
            lookup.restart()
        } else if (fetchOnline) {
            searchNetease()
        } else {
            finish([])
        }
    }

    readonly property Process localCache: Process {
        property string trackKey: ""
        readonly property string script: decodeURIComponent(Qt.resolvedUrl("../FrameDesktop/scripts/read_lx_lyrics.py").toString().replace(/^file:\/\/\//, ""))
        command: ["python.exe", "-I", script, store.title, store.artist, String(store.duration)]
        format: "json"
        timeout: 3000
        onFinished: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache(data?.lyric || "", data?.romanization || "")
        onFailed: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache("", "")
    }

    readonly property Timer lookup: Timer {
        interval: 650
        onTriggered: {
            if (store.readLxCache && !RuntimeStore.checked) {
                RuntimeStore.check()
                lookup.restart()
                return
            }
            if (store.readLxCache && RuntimeStore.pythonAvailable) {
                if (localCache.running) {
                    lookup.restart()
                    return
                }
                localCache.trackKey = store.trackKey
                localCache.run()
            } else if (store.fetchOnline) {
                store.searchNetease()
            } else {
                store.finish([])
            }
        }
    }
    readonly property Timer timeout: Timer {
        interval: 3500
        onTriggered: {
            const next = store.pendingHandler
            store.cancel()
            if (next)
                next(null)
        }
    }

}
