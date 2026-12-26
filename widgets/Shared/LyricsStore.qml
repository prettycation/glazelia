pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb

QtObject {
    id: store

    readonly property bool enabled: MediaStore.lyricsActive
    readonly property string title: MediaStore.player.available ? MediaStore.player.title : ""
    readonly property string artist: MediaStore.player.artist
    readonly property real duration: MediaStore.player.duration
    readonly property string trackKey: MediaStore.trackKey
    readonly property string track: title ? [artist, title].filter(part => part).join(" - ") : ""
    property bool fetchOnline: true
    property bool readLxCache: true
    property string lyricsDirectory: "%LOCALAPPDATA%\\YASB\\lyrics"
    property var lines: []
    property string plainLyrics: ""
    property bool lookupPending: false
    property bool retryLocalCache: false
    property var request: null
    property var cache: new Map()
    property var pendingHandler: null
    readonly property string query: encodeURIComponent(title + " " + artist)
    readonly property string state: lookupPending ? "loading" : dashboardLines.length ? "ready" : "none"
    readonly property var dashboardLines: lines.length ? lines.map(line => {
        const units = line.timedUnits?.length ? line.timedUnits : line.characterUnits
        let words = ""
        const marks = []
        for (const unit of units ?? []) {
            marks.push({ time: line.at + unit.start, offset: words.length })
            words += unit.text
        }
        const shift = words.length - words.replace(/^\s+/, "").length
        for (const mark of marks)
            mark.offset = Math.max(0, Math.min(line.words.length, mark.offset - shift))
        return { time: line.at, text: line.words, marks }
    }) : plainLyrics ? plainLyrics.split("\n").map(text => ({ time: -1, text: text.trim(), marks: [] })) : []

    onTrackKeyChanged: scheduleRefresh()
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
        lines = []
        plainLyrics = ""
        lookupPending = enabled && !!trackKey
        refreshTimer.restart()
    }
    readonly property Timer refreshTimer: Timer {
        interval: 0
        onTriggered: store.refresh()
    }

    function cancel() {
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
            let chunk
            while ((chunk = unitPattern.exec(tags[2])) !== null) {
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
                    if (chunk[3].length)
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
                if (bracketTimed && tags[2].slice(cursor).trim())
                    enhancedUnits.push({ text: tags[2].slice(cursor), start, end: start + .35 })
            }
            const words = timedUnits.length
                ? timedUnits.map(unit => unit.text).join("").trim()
                : tags[2].replace(/<\d+:\d+(?:[.:]\d+)?>/g, "").replace(bracketTimed ? endMarkers : /$^/, "").trim()
            let stamp
            while ((stamp = times.exec(tags[1])) !== null) {
                result.push({ at: Number(stamp[1]) * 60 + Number(stamp[2].replace(":", ".")) + offset, words, timedUnits, characterUnits: enhancedUnits })
                if (bracketTimed)
                    break
            }
        }
        // LDDC can export the original and a translation at the same timestamp.
        // Display the version with finer timing when only one line can lead the animation.
        result.sort((a, b) => a.at - b.at
            || (b.timedUnits.length || b.characterUnits.length) - (a.timedUnits.length || a.characterUnits.length))
        const unique = result.filter((line, index) => !index || line.at !== result[index - 1].at)
        for (let index = 0; index + 1 < unique.length; index++)
            unique[index].span = unique[index + 1].at - unique[index].at
        return unique
    }

    function refresh() {
        cancel()
        lookupPending = true
        lines = []
        plainLyrics = ""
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

    function normalized(text: string): string {
        return unescapeText(text).normalize("NFKC").toLowerCase().replace(/[\s\-–—・·.,'’"!?！？()（）]/g, "")
    }

    function sameTrack(candidateTitle: string, candidates: var, candidateDuration: real): bool {
        return normalized(candidateTitle) === normalized(title)
            && candidates.some(name => normalized(name) === normalized(artist))
            && (!(duration > 0 && candidateDuration > 0) || Math.abs(duration - candidateDuration) <= 8)
    }

    function finish(found: var) {
        lines = found
        lookupPending = false
        if (enabled && trackKey) {
            if (cache.size >= 48)
                cache.delete(cache.keys().next().value)
            cache.set(trackKey, { lines: found, plain: plainLyrics, at: Date.now() })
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

    function acceptLrc(text: string, next: var) {
        const found = parseLrc(text)
        if (found.some(line => line.words.length > 0))
            finish(found)
        else
            next()
    }

    function searchNetease() {
        readJson("https://music.163.com/api/cloudsearch/pc?type=1&limit=12&s=" + query, data => {
            const songs = data?.result?.songs ?? []
            const match = songs.find(song => store.sameTrack(song.name || "",
                (song.ar ?? []).map(person => person.name || ""), (song.dt ?? 0) / 1000))
            if (!match?.id) {
                store.searchQQ()
                return
            }
            store.readJson("https://music.163.com/api/song/lyric?lv=1&id=" + Number(match.id),
                lyric => store.acceptLrc(lyric?.lrc?.lyric || "", () => store.searchQQ()))
        })
    }

    function searchQQ() {
        readJson("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=" + query, data => {
            const songs = data?.data?.song?.itemlist ?? []
            const match = songs.find(song => store.sameTrack(song.name || "", (song.singer || "").split(/[/、&]/), 0))
            if (!match?.mid) {
                store.searchKuwo()
                return
            }
            store.readJson("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?format=json&nobase64=1&songmid="
                + encodeURIComponent(match.mid), lyric => {
                    let text = store.unescapeText(lyric?.lyric || "")
                    if (text && !text.includes("["))
                        text = Qt.atob(text)
                    store.acceptLrc(text, () => store.searchKuwo())
                }, "https://y.qq.com/portal/player.html")
        })
    }

    function searchKuwo() {
        readJson("https://search.kuwo.cn/r.s?ft=music&itemset=web_2013&rformat=json&encoding=utf8&pn=0&rn=12&all="
            + query, data => {
            const songs = data?.abslist ?? []
            const match = songs.find(song => store.sameTrack(song.SONGNAME || "",
                (song.ARTIST || "").split(/[/、&]/), Number(song.DURATION)))
            const id = /^MUSIC_(\d+)$/.exec(match?.MUSICRID || "")?.[1]
            if (!id) {
                store.finish([])
                return
            }
            store.readJson("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=" + id, lyric => {
                const found = (lyric?.data?.lrclist ?? []).map(line => ({
                    at: Number(line.time), words: store.unescapeText(line.lineLyric || "")
                })).filter(line => Number.isFinite(line.at)).sort((a, b) => a.at - b.at)
                if (found.some(line => line.words.length > 0))
                    store.finish(found)
                else
                    store.finish([])
            })
        })
    }

    function searchLrclib() {
        const params = "track_name=" + encodeURIComponent(title) + "&artist_name=" + encodeURIComponent(artist)
        readJson("https://lrclib.net/api/search?" + params, data => {
            const ranked = (Array.isArray(data) ? data : []).filter(result => result)
            ranked.sort((a, b) => Number(Boolean(b.syncedLyrics)) - Number(Boolean(a.syncedLyrics))
                || (duration > 0 ? Math.abs((Number(a.duration) || 0) - duration)
                    - Math.abs((Number(b.duration) || 0) - duration) : 0))
            for (const result of ranked) {
                const found = store.parseLrc(result.syncedLyrics || "")
                if (found.some(line => line.words.length > 0)) {
                    store.finish(found)
                    return
                }
            }
            store.plainLyrics = ranked.find(result => result.plainLyrics?.trim())?.plainLyrics.trim() || ""
            if (store.artist)
                store.searchNetease()
            else
                store.finish([])
        })
    }


    function resolveCache(text: string) {
        const found = parseLrc(text)
        if (found.some(line => line.words.length > 0)) {
            finish(found)
        } else if (retryLocalCache) {
            // Session metadata can arrive before LX has written the new track's lyric to its cache.
            retryLocalCache = false
            lookup.restart()
        } else if (fetchOnline) {
            searchLrclib()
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
        onFinished: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache(data?.lyric || "")
        onFailed: if (trackKey !== "" && trackKey === store.trackKey) store.resolveCache("")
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
                store.searchLrclib()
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
