pragma ComponentBehavior: Bound

import QtQuick
import Yasb

Item {
    id: view

    required property string title
    required property string artist
    required property real duration
    required property real position
    required property bool playing
    required property string fontFamily
    required property color highlightColor
    property bool fetchOnline: true
    property bool readLxCache: true
    property string lyricsDirectory: "%LOCALAPPDATA%\\YASB\\lyrics"

    readonly property string track: title ? [artist, title].filter(part => part).join(" - ") : ""
    property var lines: []
    property string plainLyrics: ""
    property bool lookupPending: false
    property bool retryLocalCache: false
    property var request: null
    property var cache: new Map()
    property var pendingHandler: null
    readonly property string query: encodeURIComponent(title + " " + artist)
    clip: true

    onTrackChanged: refresh()
    onFetchOnlineChanged: refresh()
    onReadLxCacheChanged: refresh()
    Component.onCompleted: refresh()
    Component.onDestruction: cancel()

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
        if (!track) {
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
        if (cache.has(track)) {
            lines = cache.get(track)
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
        if (found.length) {
            if (cache.size >= 48)
                cache.delete(cache.keys().next().value)
            cache.set(track, found)
        }
    }

    function readJson(url: string, handler: var, referer = "") {
        const xhr = new XMLHttpRequest()
        request = xhr
        xhr.open("GET", url)
        if (referer)
            xhr.setRequestHeader("Referer", referer)
        if (url.startsWith("https://lrclib.net/"))
            xhr.setRequestHeader("Lrclib-Client", "PlanetDesktop v3 (https://github.com/prettycation)")
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE && view.request === xhr)
                view.readResponse(xhr, handler)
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
            const match = songs.find(song => view.sameTrack(song.name || "",
                (song.ar ?? []).map(person => person.name || ""), (song.dt ?? 0) / 1000))
            if (!match?.id) {
                view.searchQQ()
                return
            }
            view.readJson("https://music.163.com/api/song/lyric?lv=1&id=" + Number(match.id),
                lyric => view.acceptLrc(lyric?.lrc?.lyric || "", () => view.searchQQ()))
        })
    }

    function searchQQ() {
        readJson("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=" + query, data => {
            const songs = data?.data?.song?.itemlist ?? []
            const match = songs.find(song => view.sameTrack(song.name || "", (song.singer || "").split(/[/、&]/), 0))
            if (!match?.mid) {
                view.searchKuwo()
                return
            }
            view.readJson("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?format=json&nobase64=1&songmid="
                + encodeURIComponent(match.mid), lyric => {
                    let text = view.unescapeText(lyric?.lyric || "")
                    if (text && !text.includes("["))
                        text = Qt.atob(text)
                    view.acceptLrc(text, () => view.searchKuwo())
                }, "https://y.qq.com/portal/player.html")
        })
    }

    function searchKuwo() {
        readJson("https://search.kuwo.cn/r.s?ft=music&itemset=web_2013&rformat=json&encoding=utf8&pn=0&rn=12&all="
            + query, data => {
            const songs = data?.abslist ?? []
            const match = songs.find(song => view.sameTrack(song.SONGNAME || "",
                (song.ARTIST || "").split(/[/、&]/), Number(song.DURATION)))
            const id = /^MUSIC_(\d+)$/.exec(match?.MUSICRID || "")?.[1]
            if (!id) {
                view.finish([])
                return
            }
            view.readJson("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=" + id, lyric => {
                const found = (lyric?.data?.lrclist ?? []).map(line => ({
                    at: Number(line.time), words: view.unescapeText(line.lineLyric || "")
                })).filter(line => Number.isFinite(line.at)).sort((a, b) => a.at - b.at)
                if (found.some(line => line.words.length > 0))
                    view.finish(found)
                else
                    view.finish([])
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
                const found = view.parseLrc(result.syncedLyrics || "")
                if (found.some(line => line.words.length > 0)) {
                    view.finish(found)
                    return
                }
            }
            view.plainLyrics = ranked.find(result => result.plainLyrics?.trim())?.plainLyrics.trim() || ""
            if (view.artist)
                view.searchNetease()
            else
                view.finish([])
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

    Process {
        id: localCache
        property string trackKey: ""
        readonly property string script: decodeURIComponent(Qt.resolvedUrl("../scripts/read_lx_lyrics.py").toString().replace(/^file:\/\/\//, ""))
        command: ["python.exe", "-I", script, view.title, view.artist, String(view.duration)]
        format: "json"
        timeout: 3000
        onFinished: if (trackKey === view.track) view.resolveCache(data?.lyric || "")
        onFailed: if (trackKey === view.track) view.resolveCache("")
    }

    Timer {
        id: lookup
        interval: 650
        onTriggered: {
            if (view.readLxCache) {
                localCache.trackKey = view.track
                localCache.run()
            } else {
                view.searchLrclib()
            }
        }
    }
    Timer {
        id: timeout
        interval: 3500
        onTriggered: {
            const next = view.pendingHandler
            view.cancel()
            if (next)
                next(null)
        }
    }

    CloudLyrics {
        anchors.fill: parent
        lines: view.lines
        position: view.position
        duration: view.duration
        highlightColor: view.highlightColor
        fontFamily: view.fontFamily
    }

    // Three descending guide marks echo the lyric layout at rest.
    Item {
        id: emptyMark
        readonly property bool missing: view.title.length > 0 && !view.lookupPending
            && view.lines.length === 0 && view.plainLyrics.length === 0

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 14
        anchors.bottomMargin: 16
        width: 35
        height: 23
        opacity: missing ? .46 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutQuad } }

        Repeater {
            model: 3

            Item {
                id: markStroke
                required property int index
                x: index * 6
                y: index * 7
                width: 21 - index * 3
                height: 7
                Rectangle {
                    width: parent.width
                    height: 1
                    y: 3
                    color: view.highlightColor
                }
                Rectangle {
                    width: 1
                    height: parent.height
                    x: markStroke.index % 2 === 0 ? 2 : markStroke.width - 3
                    color: view.highlightColor
                }
            }
        }
    }

    Text {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        visible: view.title !== "" && view.lines.length === 0 && view.plainLyrics.length > 0
        text: view.plainLyrics
        width: Math.min(420, view.width)
        maximumLineCount: 12
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignRight
        textFormat: Text.PlainText
        color: "#c0c0c0"
        font.family: view.fontFamily
        font.pixelSize: 14
        style: Text.Outline
        styleColor: Qt.rgba(0, 0, 0, 0.72)
    }
}
