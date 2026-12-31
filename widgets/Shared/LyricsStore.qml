pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb
import "LyricsMatch.js" as Match
import "LyricsSelection.js" as Selection
import "LyricsFolia.js" as Folia
import "LyricsQQ.js" as QQ
import "LyricsTtml.js" as Ttml
import "LyricsTiming.js" as Timing

QtObject {
    id: store

    readonly property bool enabled: MediaStore.lyricsActive
    readonly property string title: MediaStore.player.available ? MediaStore.player.title : ""
    readonly property string artist: MediaStore.player.artist
    readonly property string album: MediaStore.player.albumTitle
    readonly property real duration: MediaStore.player.duration
    property real lookupDuration: 0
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
    property var selected: null
    property var probed: new Set()
    property bool amllLimited: false
    property bool retryFolia: false
    readonly property bool useFolia: Environment.value("GLAZELIA_FOLIA") === "1"
    readonly property string neteaseApi: (Environment.value("GLAZELIA_NETEASE_API") || "").trim().replace(/\/+$/, "")
    readonly property var target: ({ title: Match.songTitle(title, artist), artists: Match.credits(artist), album, duration })
    readonly property string leadArtist: target.artists[0] || ""
    readonly property string query: encodeURIComponent((target.title + " " + leadArtist).trim())
    readonly property string state: lookupPending ? "loading" : dashboardLines.length ? "ready" : "none"
    // Keep the highlighted line stable until the next cue or a seek. The
    // playback clock never drives Timing.prepare or rebuilds the layout.
    property var heldLines: null
    property real holdStart: 0
    property real holdEnd: 0
    readonly property var displayLines: heldLines || Timing.prepare(lines, romanizationLines, duration)
    readonly property Connections upgradeClock: Connections {
        target: MediaStore
        enabled: store.heldLines !== null
        function onPlayheadChanged() {
            if (MediaStore.playhead < store.holdStart || MediaStore.playhead >= store.holdEnd)
                store.heldLines = null
        }
    }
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
    // SMTC can publish a title before the recording length is available.
    onDurationChanged: {
        if (enabled && trackKey && duration > 0 && !sameDuration(lookupDuration))
            scheduleRefresh()
    }
    onPlayingChanged: if (playing && waitingForPlayback) startOnline()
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
        cancelRequest()
    }

    function cancelRequest() {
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
        selected = null
        heldLines = null
        probed = new Set()
        amllLimited = false
        retryFolia = false
        lines = []
        plainLyrics = ""
        translationLines = []
        romanizationLines = []
    }

    function sameDuration(previous: real): bool {
        return !(duration > 0) || (previous > 0 && Math.abs(previous - duration) <= 5)
    }

    function refresh() {
        cancel()
        lookupDuration = duration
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
        const cached = cache.get(trackKey)
        if (cached && sameDuration(cached.duration)) {
            lines = cached.lines
            plainLyrics = cached.plain
            translationLines = cached.translation
            romanizationLines = cached.romanization
            selected = cached.selected
            lookupPending = false
            if (selected?.complete || Date.now() - cached.at < 60000)
                return
        }
        if (readLxCache || fetchOnline)
            lookup.restart()
        else
            lookupPending = false
    }

    function unescapeText(text: string): string {
        return text.replace(/&#(\d+);/g, (_, code) => String.fromCharCode(Number(code)))
            .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&apos;|&#39;/g, "'")
    }

    function offer(track: var, confident = true): bool {
        if (!track?.lines?.length || (!confident && selected?.confident))
            return false
        const quality = Selection.quality(track.lines, duration, confident)
        if (!Selection.inRange(quality, duration) || !Selection.prefer(quality, selected))
            return false
        if (lines.length) {
            const now = MediaStore.playhead
            const active = displayLines.filter(line => line.at <= now).pop()
            if (active?.words) {
                const next = track.lines.find(line => line.at > now)
                const previousNext = displayLines.find(line => line.at > now)
                holdStart = now
                holdEnd = Math.min(next?.at ?? Infinity, previousNext?.at ?? Infinity, duration > 0 ? duration : Infinity)
                if (Number.isFinite(holdEnd) && holdEnd > now)
                    heldLines = displayLines
            }
        }
        quality.snapshot = !!track.song
        // Carry auxiliary tracks across a timing upgrade only for a shared platform ID.
        quality.sourceIds = track.sourceIds || []
        const sameRecording = quality.sourceIds.some(id => selected?.sourceIds?.includes(id))
        selected = quality
        lines = track.lines
        if (track.translation?.length || !sameRecording)
            translationLines = track.translation || []
        if (track.romanization?.length || !sameRecording)
            romanizationLines = track.romanization || []
        plainLyrics = ""
        lookupPending = false
        return quality.complete
    }

    function finish() {
        if (retryFolia && !selected?.complete && playing && fetchOnline) {
            retryFolia = false
            readFolia(() => store.finish(), false)
            return
        }
        lookupPending = false
        // The snapshot can change with Folia's clip, offset or active source.
        if (enabled && trackKey && !selected?.snapshot) {
            if (cache.size >= 48 && !cache.has(trackKey))
                cache.delete(cache.keys().next().value)
            cache.set(trackKey, { lines, plain: plainLyrics, at: Date.now(), duration, selected,
                translation: translationLines, romanization: romanizationLines })
        }
    }

    function readJson(url: string, handler: var, referer = "", body = null, wait = 3500) {
        const xhr = new XMLHttpRequest()
        request = xhr
        xhr.open(body ? "POST" : "GET", url)
        if (body)
            xhr.setRequestHeader("Content-Type", "application/json")
        if (referer)
            xhr.setRequestHeader("Referer", referer)
        if (url.startsWith("https://lrclib.net/"))
            xhr.setRequestHeader("Lrclib-Client", "Glazelia (https://github.com/prettycation/glazelia)")
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE && store.request === xhr)
                store.readResponse(xhr, handler)
        }
        pendingHandler = handler
        timeout.interval = wait
        timeout.restart()
        if (body)
            xhr.send(JSON.stringify(body))
        else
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
        handler(result, xhr.status)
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
        const lrc = parseLrc(text)
        const yrcQuality = Selection.quality(yrc, duration)
        const lrcQuality = Selection.quality(lrc, duration)
        const validYrc = Selection.inRange(yrcQuality, duration)
        const validLrc = Selection.inRange(lrcQuality, duration)
        if (!validYrc && !validLrc)
            return null
        // On a tie, YRC can still supply a useful end time for a whole-line cue.
        const found = !validYrc || (validLrc && Selection.prefer(lrcQuality, yrcQuality)) ? lrc : yrc
        const translated = lyricText(body.ytlrc) || lyricText(main?.ytlrc)
        const romanized = lyricText(body.yromalrc) || lyricText(main?.yromalrc)
        return { lines: found,
            translation: auxiliaryTrack(translated, lyricText(body.tlyric) || lyricText(main?.tlyric)),
            romanization: auxiliaryTrack(romanized, lyricText(body.romalrc) || lyricText(main?.romalrc)) }
    }

    function wordTimed(found: var): bool {
        return found.some(line => Selection.boundaries(line) > 0)
    }

    function startOnline() {
        if (!fetchOnline || (!leadArtist && !album && !(duration > 0))) {
            finish()
            return
        }
        // A paused session can outlive its player. Keep local results visible.
        if (!playing) {
            waitingForPlayback = true
            lookupPending = false
            return
        }
        waitingForPlayback = false
        if (useFolia)
            readFolia(() => store.searchNetease(), true)
        else
            searchNetease()
    }

    function readFolia(next: var, first: bool) {
        readJson("http://127.0.0.1:32109/v1/lyric", (data, status) => {
            const track = Folia.parse(data, store.duration)
            if (track && Match.confident(store.target, track.song)) {
                for (const field of ["lines", "translation", "romanization"])
                    track[field] = store.sortedLines(track[field])
                if (store.offer(track)) {
                    store.finish()
                    return
                }
            }
            if (first && status === 200) {
                // The player may publish metadata or a line fallback before word timing arrives.
                store.retryFolia = true
            }
            next()
        }, "", null, 700)
    }

    function candidates(songs: var): var {
        const ranked = Match.rank(target, songs)
        return lines.length ? ranked.filter(song => Match.confident(target, song)) : ranked
    }

    function neteaseLimited(data: var, status: int): bool {
        return status === 429 || [-460, -462, 405, 429].includes(Number(data?.code))
    }

    function searchNetease() {
        const api = /^https?:\/\/[^?#]+$/i.test(neteaseApi) ? neteaseApi : ""
        lookupNetease(Match.searchTerms(target, artist), api)
    }

    function lookupNetease(terms: var, api: string, index = 0) {
        const url = api ? api + "/cloudsearch?type=1&limit=12&keywords="
            : "https://music.163.com/api/cloudsearch/pc?type=1&limit=12&s="
        readJson(url + encodeURIComponent(terms[index]), (data, status) => {
            if (store.neteaseLimited(data, status)) {
                store.searchQQ()
                return
            }
            const results = Match.list(data?.result?.songs || data?.data?.result?.songs)
            const songs = results.filter(song => song?.id).map(Match.netease).filter(song => /^\d+$/.test(song.id))
            const ranked = store.candidates(songs)
            if (ranked.length) {
                const unique = ranked.filter((song, i) => ranked.findIndex(item => item.id === song.id) === i)
                store.tryNetease(unique.slice(0, 2), api)
            } else if (index + 1 < terms.length && (data?.result || data?.data?.result)) {
                store.lookupNetease(terms, api, index + 1)
            } else if (api) {
                store.lookupNetease(terms, "")
            } else {
                store.searchQQ()
            }
        }, api ? "" : "https://music.163.com/")
    }

    function tryNetease(songs: var, api: string) {
        if (!songs.length) {
            searchQQ()
            return
        }
        const song = songs.shift()
        const confident = Match.confident(target, song)
        const next = () => store.tryNetease(songs, api)
        if (!confident && lines.length) {
            next()
            return
        }
        const urls = ["https://music.163.com/api/song/lyric/v1?id=" + song.id + "&lv=-1&kv=-1&tv=-1&rv=-1&yv=1"]
        if (api)
            urls.unshift(api + "/lyric/new?id=" + song.id)
        function attempt() {
            // The legacy endpoint only supplies line timing.
            const url = urls.shift() || "https://music.163.com/api/song/lyric?lv=1&id=" + song.id
            store.readJson(url, (data, status) => {
                if (store.neteaseLimited(data, status)) {
                    store.readAmll("ncmMusicId", song.id, () => store.searchQQ(), confident)
                    return
                }
                const result = store.neteaseTracks(data)
                if (result)
                    result.sourceIds = ["ncmMusicId:" + song.id]
                if (result?.pure) {
                    if (confident && !store.lines.length)
                        store.finish()
                    else
                        next()
                } else if (store.offer(result, confident)) {
                    store.finish()
                } else if (urls.length || (!store.lines.length && !url.includes("/lyric?"))) {
                    attempt()
                } else {
                    store.readAmll("ncmMusicId", song.id, next, confident)
                }
            }, url.startsWith("https://music.163.com/") ? "https://music.163.com/" : "")
        }
        attempt()
    }

    function readAmll(field: string, id: string, next: var, confident: bool, searched = false) {
        const key = field + ":" + id
        if (!id || amllLimited || probed.has(key) || (!confident && selected?.confident)) {
            next()
            return
        }
        probed.add(key)
        readJson("https://api.amll.dev/v1/lyrics/get?" + field + "=" + encodeURIComponent(id), (data, status) => {
            if (status === 429 || data?.status === 429)
                store.amllLimited = true
            const ttml = data?.status === 200 ? data.data?.lyrics : ""
            const found = typeof ttml === "string" ? store.sortedLines(Ttml.parseTtml(ttml)) : []
            if (Ttml.fits(found, store.duration, searched, store.lines)
                    && store.offer({ lines: found, sourceIds: [key] }, confident))
                store.finish()
            else
                next()
        })
    }

    // One metadata search after both platforms' ID probes. Only broaden the
    // query after a successful response without a usable match.
    function searchAmll(queries: var) {
        const done = () => store.lines.length ? store.finish() : store.searchLrclib()
        if (!queries.length || amllLimited) {
            done()
            return
        }
        readJson("https://api.amll.dev/v1/lyrics/search?" + queries.shift() + "&pageSize=12", (data, status) => {
            if (status === 429 || data?.status === 429) {
                store.amllLimited = true
                done()
                return
            }
            const items = data?.data?.items
            const entries = Match.amllEntries(store.target, items)
            const untried = ref => !store.probed.has(ref.field + ":" + ref.id)
            const match = Match.amll(store.target, entries.filter(entry => entry.ids.some(untried)))
            if (match) {
                const [first, second] = match.ids.filter(untried)
                const retry = () => store.readAmll(second.field, second.id, done, true, true)
                store.readAmll(first.field, first.id, second ? retry : done, true, true)
            } else if (Array.isArray(items) && queries.length)
                store.searchAmll(queries)
            else
                done()
        })
    }

    function qqCandidates(data: var): var {
        const ranked = candidates(QQ.songs(data))
        return ranked.filter((song, index) => ranked.findIndex(other =>
            (song.mid && song.mid === other.mid) || (song.id && song.id === other.id)) === index).slice(0, 2)
    }

    function searchQQ() {
        const done = () => store.searchAmll(Match.amllQueries(store.target))
        if (!leadArtist) {
            done()
            return
        }
        const referer = "https://y.qq.com/portal/player.html"
        const term = (target.title + " " + leadArtist).trim()
        readJson("https://u.y.qq.com/cgi-bin/musicu.fcg", (data, status) => {
            if (status === 429 || QQ.limited(data)) {
                done()
                return
            }
            const songs = store.qqCandidates(data)
            if (songs.length) {
                store.tryQQ(songs, done)
                return
            }
            store.readJson("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=" + store.query, box => {
                store.tryQQ(store.qqCandidates(box), done)
            }, referer)
        }, referer, QQ.searchBody(term))
    }

    function tryQQ(songs: var, done: var) {
        if (!songs.length) {
            done()
            return
        }
        const song = songs.shift()
        const confident = Match.confident(target, song)
        const next = () => store.tryQQ(songs, done)
        if (!confident && lines.length) {
            next()
            return
        }
        // AMLL indexes QQ recordings by either mid or numeric song ID.
        const byId = () => store.readAmll("qqMusicId", song.id, next, confident)
        if (!song.mid) {
            byId()
            return
        }
        readJson("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?format=json&nobase64=1&songmid="
            + encodeURIComponent(song.mid), (lyric, status) => {
                if (status === 429 || QQ.limited(lyric)) {
                    // Stop asking QQ but retain the identifiers for AMLL.
                    songs.length = 0
                    store.readAmll("qqMusicId", song.mid, byId, confident)
                    return
                }
                let text = store.unescapeText(store.lyricText(lyric))
                if (text && !text.includes("[")) {
                    try { text = Qt.atob(text) } catch (error) { text = "" }
                }
                const track = { lines: store.parseLrc(text),
                    sourceIds: [song.mid, song.id].filter(Boolean).map(id => "qqMusicId:" + id),
                    translation: store.parseLrc(store.unescapeText(store.lyricText(lyric?.trans))) }
                if (store.offer(track, confident))
                    store.finish()
                else
                    store.readAmll("qqMusicId", song.mid, byId, confident)
            }, "https://y.qq.com/portal/player.html")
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
                store.offer({ lines: found }, Match.confident(store.target, result))
                if (store.lines.length) {
                    store.finish()
                    return
                }
            }
            store.plainLyrics = ranked.find(result => typeof result.plain === "string" && result.plain.trim())?.plain.trim() || ""
            if (store.leadArtist)
                store.searchKuwo()
            else
                store.finish()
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
                store.finish()
                return
            }
            store.readJson("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=" + match.id, lyric => {
                const found = Match.list(lyric?.data?.lrclist).filter(Boolean).map(line => ({
                    at: Number(line.time), words: store.unescapeText(String(line.lineLyric || "")).trim(),
                    timedUnits: [], characterUnits: []
                })).filter(line => Number.isFinite(line.at))
                store.offer({ lines: store.sortedLines(found) }, Match.confident(store.target, match))
                store.finish()
            })
        })
    }

    function resolveCache(data: var) {
        const hadLines = lines.length > 0
        const candidates = Array.isArray(data?.candidates) ? data.candidates : [data]
        for (const candidate of candidates) {
            offer({ lines: parseLrc(lyricText(candidate)),
                romanization: parseLrc(lyricText(candidate?.romanization)),
                translation: parseLrc(lyricText(candidate?.translation)) })
        }
        if (!hadLines)
            heldLines = null
        if (selected?.complete) {
            finish()
        } else if (!lines.length && retryLocalCache) {
            // Metadata can arrive before LX has written the lyric.
            retryLocalCache = false
            lookup.restart()
        } else {
            startOnline()
        }
    }

    readonly property Process localCache: Process {
        property string trackKey: ""
        readonly property string script: decodeURIComponent(Qt.resolvedUrl("../FrameDesktop/scripts/read_lx_lyrics.py").toString().replace(/^file:\/\/\//, ""))
        command: ["python.exe", "-I", script, store.title, store.artist, String(store.duration)]
        format: "json"
        timeout: 3000
        onFinished: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache(data)
        onFailed: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache(null)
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
            } else {
                store.startOnline()
            }
        }
    }
    readonly property Timer timeout: Timer {
        interval: 3500
        onTriggered: {
            const next = store.pendingHandler
            store.cancelRequest()
            if (next)
                next(null, 0)
        }
    }

}
