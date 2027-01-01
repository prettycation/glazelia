pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb
import "LyricsMatch.js" as Match
import "LyricsSelection.js" as Selection
import "LyricsCodec.mjs" as Codec
import "LyricsKugou.js" as Kugou
import "LyricsNative.js" as Native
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
    property var plainRecording: null
    property var plainFallback: null
    property var pureRecordings: null
    property var translationLines: []
    property var romanizationLines: []
    property bool lookupPending: false
    property bool waitingForPlayback: false
    readonly property bool playing: MediaStore.player.playing
    property bool retryLocalCache: false
    property var request: null
    property var cache: new Map()
    property var pendingHandler: null
    property var providerFailures: new Map()
    property var selected: null
    property var fallbacks: []
    property var probed: new Set()
    property var recordingsById: new Map()
    property var remainingSources: []
    readonly property string neteaseApi: (Environment.value("GLAZELIA_NETEASE_API") || "").trim().replace(/\/+$/, "")
    property string preferredSource: neteaseApi ? "netease" : "qq"
    readonly property var target: ({ title: Match.songTitle(title, artist), artists: Match.credits(artist), album, duration })
    readonly property string leadArtist: target.artists[0] || ""
    readonly property string query: encodeURIComponent((target.title + " " + leadArtist).trim())
    readonly property string state: lookupPending ? "loading" : dashboardLines.length ? "ready" : "none"
    // Keep the highlighted line stable until the next cue or a seek. The
    // playback clock never drives Timing.prepare or rebuilds the layout.
    property var heldLines: null
    property var heldSelection: null
    property real holdStart: 0
    property real holdEnd: 0
    readonly property var displayLines: heldLines || Timing.prepare(lines, romanizationLines, duration)
    readonly property Connections upgradeClock: Connections {
        target: MediaStore
        enabled: store.heldLines !== null
        function onPlayheadChanged() {
            if (MediaStore.playhead < store.holdStart || MediaStore.playhead >= store.holdEnd)
                store.releaseHold()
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
    // Qt can emit durationChanged before the derived target has updated.
    onTargetChanged: {
        if (enabled && trackKey && duration > 0)
            checkDuration()
    }
    onPlayingChanged: if (playing && waitingForPlayback) startOnline()
    onEnabledChanged: {
        if (enabled && readLxCache)
            RuntimeStore.check()
        scheduleRefresh()
    }
    onFetchOnlineChanged: { cache.clear(); scheduleRefresh() }
    onPreferredSourceChanged: { cache.clear(); scheduleRefresh() }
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

    function releaseHold() {
        heldLines = null
        heldSelection = null
    }

    function clearTimedLyrics() {
        releaseHold()
        selected = null
        fallbacks = []
        lines = []
        translationLines = []
        romanizationLines = []
    }

    function clearLyrics() {
        clearTimedLyrics()
        probed = new Set()
        recordingsById = cache.get(trackKey)?.recordingsById || new Map()
        plainLyrics = ""
        plainRecording = null
        plainFallback = null
        pureRecordings = null
    }

    function sameDuration(previous: real): bool {
        return !(duration > 0) || (previous > 0 && Math.abs(previous - duration) <= 5)
    }

    function fresh(cached: var): bool {
        return cached?.at !== undefined && Date.now() - cached.at < 60000
    }

    function validInstrumental(cached: var): bool {
        return !!cached?.pureRecordings && sameDuration(cached.duration) && fresh(cached)
            && Match.confidence(target, cached.pureRecordings) === true
    }

    function recheck(previous: var, freshGroup = null, atDuration = duration): var {
        if (!previous || !Selection.inRange(previous, atDuration))
            return null
        const group = recordingsById.get(previous.sourceIds[0])
        const criteria = atDuration === duration ? target : Object.assign({}, target, { duration: atDuration })
        const trusted = Match.confidence(criteria, group?.recordings || previous.recordings)
        if (trusted === null)
            return null
        // A fresh provider match can confirm cached timing even when the
        // lyric request fails. Duration changes and AMLL links alone cannot.
        const initial = previous.initiallyConfident || (trusted && group === freshGroup)
        const quality = Selection.withDuration(previous, atDuration, initial && trusted)
        quality.validDuration = atDuration
        quality.initiallyConfident = initial
        return quality
    }

    function timedResult(): var {
        return { selected, lines, translation: translationLines, romanization: romanizationLines }
    }

    function plainResult(): var {
        return { plain: plainLyrics, plainRecording, plainFallback }
    }

    // Keep the LRCLIB candidate independent of what the dashboard can show.
    // A timed result, an instrumental verdict or a duration change can hide it.
    function updatePlain() {
        const show = plainFallback && !selected && !pureRecordings && Match.eligible(target, plainFallback.recording)
        plainLyrics = show ? plainFallback.text : ""
        plainRecording = show ? plainFallback.recording : null
        if (show)
            lookupPending = false
        // A duration correction can restore the text after finish(), without
        // another request. Keep the original retry time and recording evidence.
        const cached = cache.get(trackKey)
        if (plainFallback && cached?.plainFallback === plainFallback)
            Object.assign(cached, plainResult())
    }

    function applyResult(result: var) {
        selected = result.selected
        lines = result.lines
        translationLines = result.translation
        romanizationLines = result.romanization
        updatePlain()
        lookupPending = false
    }

    function preferred(quality: var, current: var): bool {
        return (quality.confident || !current?.confident) && Selection.prefer(quality, current)
    }

    function recordingKey(quality: var): var {
        const id = quality.sourceIds[0]
        if (id)
            return recordingsById.get(id) || id
        return quality.recordings.length ? JSON.stringify(quality.recordings) : "lx"
    }

    // Keep the best fallback per recording, including late LX hits and
    // downloads temporarily outranked while the player refines its duration.
    function independentResults(winner: var, earlier: var): var {
        const current = winner && recordingKey(winner)
        const saved = new Map()
        const onlineLimit = 8
        for (const result of earlier) {
            const key = recordingKey(result.selected)
            if (key === current)
                continue
            const previous = saved.get(key)
            const onlineCount = saved.size - (saved.has("lx") ? 1 : 0)
            if (!previous && key !== "lx" && onlineCount >= onlineLimit)
                continue
            if (!previous || preferred(result.selected, previous.selected))
                saved.set(key, result)
        }
        return Array.from(saved.values())
    }

    // Re-evaluate candidates against the latest aliases, including the
    // recording still on screen while an upgrade waits for the next cue.
    function reconsider(current: var, alternatives: var, freshGroup = null) {
        if (heldSelection && !recheck(heldSelection))
            releaseHold()
        let best = null
        const remaining = []
        for (const result of [current].concat(alternatives)) {
            const previous = result.selected
            const quality = recheck(previous, freshGroup)
            const checked = { selected: quality || previous, lines: result.lines,
                translation: result.translation, romanization: result.romanization }
            if (!quality) {
                // A temporary duration can put a recording outside the match
                // window. Retain it for revalidation if its old match still holds.
                if (previous && previous.validDuration !== duration && recheck(previous, null, previous.validDuration))
                    remaining.push(checked)
                continue
            }
            if (preferred(quality, best?.selected)) {
                if (best)
                    remaining.push(best)
                best = checked
            } else {
                remaining.push(checked)
            }
        }
        const saved = independentResults(best?.selected, remaining)
        if (best) {
            if (best.lines !== current.lines)
                releaseHold()
            applyResult(best)
        } else if (current.selected) {
            clearTimedLyrics()
            updatePlain()
            lookupPending = !plainLyrics
        }
        // Even an empty retry must carry suspended recordings through finish().
        fallbacks = saved
    }

    function checkDuration() {
        if (!sameDuration(lookupDuration) || (plainRecording && !Match.eligible(target, plainRecording))
                || (!lines.length && !!pureRecordings !== validInstrumental(cache.get(trackKey)))) {
            scheduleRefresh()
            return
        }
        if (!selected) {
            if (lines.length || pureRecordings || (!fallbacks.length && !plainFallback))
                return
            const manual = manualLyrics()
            if (manual.length) {
                cancel()
                clearLyrics()
                lines = manual
                lookupPending = false
                return
            }
            if (fallbacks.length)
                reconsider(timedResult(), fallbacks)
            if (!selected)
                updatePlain()
            // Keep the current request and its remaining providers when
            // only line timing has recovered.
            if (selected?.complete) {
                cancel()
                finish()
            }
            return
        }
        const previous = selected
        reconsider(timedResult(), fallbacks)
        // A duration correction can interrupt the first lookup before finish()
        // has saved any lyrics. Keep the candidates without starting a cooldown.
        if (!selected && fallbacks.length && (request || cache.get(trackKey)?.at === undefined))
            cacheTrack(Object.assign({ duration: lookupDuration, fallbacks, recordingsById }, plainResult()))
        if (!selected || (!request && !waitingForPlayback
                && (previous.confident !== selected.confident || previous.short !== selected.short)))
            scheduleRefresh()
    }

    function manualLyrics(): var {
        const path = lyricsDirectory + "\\" + track.replace(/[<>:"/\\|?*]/g, "_") + ".lrc"
        if (!FileStore.exists(path))
            return []
        const manual = parseLrc(FileStore.read(path))
        return manual.some(line => line.words.length > 0) ? manual : []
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
        lines = manualLyrics()
        if (lines.length) {
            lookupPending = false
            return
        }
        const cached = cache.get(trackKey)
        if (cached?.duration !== undefined && sameDuration(cached.duration)) {
            plainFallback = cached.plainFallback
            if (validInstrumental(cached)) {
                pureRecordings = cached.pureRecordings
                updatePlain()
                lookupPending = false
                return
            }
            // Timed alternatives belong to independent recordings. A stale
            // instrumental verdict or plain lyric cannot rule them out.
            if (cached.selected || cached.fallbacks.length)
                reconsider(cached.selected ? cached : timedResult(), cached.fallbacks)
            if (!selected)
                updatePlain()
            // A suspended text warrants a lookup at the corrected duration.
            // Once that lookup finishes, toggling lyrics must respect its retry time.
            const sameMillis = Math.round(cached.duration * 1000) === Math.round(duration * 1000)
            const miss = !cached.selected && !cached.pureRecordings && (!plainFallback || sameMillis)
            const reusePlain = cached.plainPendingDuration === undefined && (plainLyrics || miss)
            if (selected?.complete || (fresh(cached) && (selected || reusePlain))) {
                lookupPending = false
                return
            }
        } else if (cached?.plainPendingDuration !== undefined && sameDuration(cached.plainPendingDuration)) {
            // A replacement can outlive the previous lookup's duration window.
            // Recheck just its recording and still schedule the interrupted lookup.
            plainFallback = cached.plainFallback
            updatePlain()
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

    function offer(track: var, confident = true, recordings = []): bool {
        if (!track?.lines?.length)
            return false
        // A response can arrive after SMTC has refined the track duration.
        const trusted = Match.confidence(target, recordings)
        if (trusted === null)
            return false
        const sourceIds = track.sourceIds || []
        const aliases = recordingsById.get(sourceIds[0])?.ids || sourceIds
        const matches = result => result.selected?.sourceIds.some(id => aliases.includes(id))
        const current = timedResult()
        const prior = matches(current) ? current : fallbacks.find(result => matches(result) && recheck(result.selected))
        const initial = prior ? prior.selected.initiallyConfident : confident
        const quality = Selection.quality(track.lines, duration, initial && trusted)
        if (!Selection.inRange(quality, duration))
            return false
        quality.validDuration = duration
        // Only native IDs establish the provenance of auxiliary tracks.
        // An AMLL upload can link other providers to the same recording.
        const sharedSource = sourceIds.some(id => prior?.selected.auxiliaryIds.includes(id))
        quality.sourceIds = sourceIds
        quality.auxiliaryIds = track.amll && sharedSource ? prior.selected.auxiliaryIds : sourceIds
        quality.initiallyConfident = initial
        quality.recordings = recordings.map(Match.recording)
        const result = { selected: quality, lines: track.lines,
            translation: track.translation?.length ? track.translation : sharedSource ? prior.translation : [],
            romanization: track.romanization?.length ? track.romanization : sharedSource ? prior.romanization : [] }
        if (!preferred(quality, selected)) {
            fallbacks = independentResults(selected, fallbacks.concat([result]))
            return !!(prior === current && selected.complete)
        }
        if (lines.length) {
            const now = MediaStore.playhead
            const active = displayLines.filter(line => line.at <= now).pop()
            if (active?.words) {
                const next = track.lines.find(line => line.at > now)
                const previousNext = displayLines.find(line => line.at > now)
                holdStart = now
                holdEnd = Math.min(next?.at ?? Infinity, previousNext?.at ?? Infinity,
                    heldLines ? holdEnd : Infinity, duration > 0 ? duration : Infinity)
                if (Number.isFinite(holdEnd) && holdEnd > now && !heldLines) {
                    heldSelection = selected
                    heldLines = displayLines
                }
            }
        }
        fallbacks = independentResults(quality, selected ? [current].concat(fallbacks) : fallbacks)
        applyResult(result)
        return quality.complete
    }

    function cacheTrack(entry: var) {
        if (!enabled || !trackKey)
            return
        if (cache.size >= 48 && !cache.has(trackKey))
            cache.delete(cache.keys().next().value)
        cache.set(trackKey, entry)
    }

    function finish() {
        lookupPending = false
        cacheTrack(Object.assign(timedResult(), plainResult(), { pureRecordings,
            at: Date.now(), duration, fallbacks, recordingsById }))
    }

    function coolingDown(provider: string): bool {
        return providerFailures.get(provider)?.until > Date.now()
    }

    function refused(provider: string, data: var, status: int): bool {
        if (status === 403 || status === 429)
            return true
        if (provider === "netease" || provider === "netease-api")
            return [-460, -462, 405, 429].includes(Number(data?.code))
        if (provider === "qq")
            return QQ.limited(data)
        if (provider === "kugou")
            return Kugou.limited(data)
        return provider === "amll" && Number(data?.status) === 429
    }

    // Share backoff across tracks and hosts of one provider. Only completed
    // requests and timeouts reach this callback, never an aborted track change.
    function readJson(provider: string, url: string, handler: var, referer = "", body = null, wait = 3500) {
        if (coolingDown(provider)) {
            handler(null, true)
            return
        }
        const complete = (data, status) => {
            const failed = status === 0 || status >= 500
            const count = failed ? (store.providerFailures.get(provider)?.count || 0) + 1 : 0
            const blocked = count >= 3 || store.refused(provider, data, status)
            if (blocked)
                store.providerFailures.set(provider, { until: Date.now() + 5 * 60 * 1000 })
            else if (count)
                store.providerFailures.set(provider, { count })
            else
                store.providerFailures.delete(provider)
            handler(blocked ? null : data, blocked)
        }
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
                store.readResponse(xhr, complete, url.startsWith("https://search.kuwo.cn/r.s?"))
        }
        pendingHandler = complete
        timeout.interval = wait
        timeout.restart()
        if (body)
            xhr.send(JSON.stringify(body))
        else
            xhr.send()
    }

    function readResponse(xhr: var, handler: var, kuwoSearch: bool) {
        timeout.stop()
        request = null
        pendingHandler = null
        let result = null
        if (xhr.status === 200) {
            try {
                result = JSON.parse(kuwoSearch ? kuwoSearchJson(xhr.responseText) : xhr.responseText)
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

    function auxiliaryTrack(yrc: string, lrc: string, preferYrc: bool): var {
        // The YRC companion fields can carry either token timings or ordinary LRC.
        for (const text of (preferYrc ? [yrc, lrc] : [lrc, yrc])) {
            if (!text)
                continue
            const timed = parseYrc(text)
            if (timed.length)
                return timed
            const regular = parseLrc(text)
            if (regular.some(row => row.words))
                return regular
        }
        return []
    }

    function neteaseTracks(response: var): var {
        const body = response?.lrc || response?.yrc ? response : response?.data || response
        const main = body?.lrc
        const text = lyricText(main) || lyricText(body?.lyric) || lyricText(body?.lyrics)
        const notice = text.replace(/\[[^\]]*\]|<[\d:.,]+>|\(\d+,\d+,\d+\)|[\s,，。!！.]/g, "")
        if ([response, body, main, body?.yrc, main?.yrc].some(track => track?.pureMusic === true)
            || /^(?:此歌曲为没有填词的)?[纯純]音[乐樂]敬?[请請][您你]?欣[赏賞]$/.test(notice))
            return { pure: true }
        // A translation's instrumental flag is only useful without a usable main track.
        const empty = body?.ytlrc?.pureMusic === true || body?.tlyric?.pureMusic === true ? { pure: true } : null
        if (!body || body.uncollected || body.nolyric)
            return empty
        const yrc = parseYrc(lyricText(body.yrc) || lyricText(main?.yrc))
        const lrc = parseLrc(text)
        const yrcQuality = Selection.quality(yrc, duration)
        const lrcQuality = Selection.quality(lrc, duration)
        const validYrc = Selection.inRange(yrcQuality, duration)
        const validLrc = Selection.inRange(lrcQuality, duration)
        if (!validYrc && !validLrc)
            return empty
        // On a tie, YRC can still supply a useful end time for a whole-line cue.
        const preferYrc = validYrc && (!validLrc || !Selection.prefer(lrcQuality, yrcQuality))
        const field = key => store.lyricText(body[key]) || store.lyricText(main?.[key])
        return { lines: preferYrc ? yrc : lrc,
            translation: auxiliaryTrack(field("ytlrc"), field("tlyric"), preferYrc),
            romanization: auxiliaryTrack(field("yromalrc"), field("romalrc"), preferYrc) }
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
        lookupPending = !lines.length && !plainLyrics
        const sources = ["qq", "netease", "amll", "kugou"]
        const index = sources.indexOf(preferredSource)
        if (index > 0)
            sources.unshift(sources.splice(index, 1)[0])
        remainingSources = sources
        nextSource()
    }

    function nextSource() {
        switch (remainingSources.shift()) {
        case "qq": searchQQ(); break
        case "netease": searchNetease(); break
        case "amll": searchAmll(Match.amllQueries(target)); break
        case "kugou": searchKugou(); break
        default:
            if (lines.length)
                finish()
            else
                searchLrclib()
        }
    }

    function candidates(songs: var): var {
        const ranked = Match.rank(target, songs)
        return lines.length ? ranked.filter(song => Match.confident(target, song)) : ranked
    }

    // All aliases of a recording share one group, even before a provider
    // supplies its duration. Merge entire groups when a new ID links them.
    function linkRecordings(keys: var, song = null): var {
        const previous = recordingsById.get(keys[0])
        if (!song && previous && keys.every(key => recordingsById.get(key) === previous))
            return previous.recordings
        const aliases = new Set(keys)
        // Identical credits on different IDs must stay independent when
        // QQ later supplies additional singers for just one mid.
        const linked = new Map()
        const remember = record => linked.set(JSON.stringify([record.mid, record.id, Match.recording(record)]), record)
        for (const key of keys) {
            const known = recordingsById.get(key)
            if (known) {
                known.ids.forEach(id => aliases.add(id))
                known.recordings.forEach(remember)
            }
        }
        if (song)
            remember(song)
        const group = { ids: Array.from(aliases), recordings: Array.from(linked.values()) }
        for (const id of group.ids)
            recordingsById.set(id, group)
        // A track change can interrupt the first lookup. Remember its IDs
        // immediately, but only finish() starts the cache retry timer.
        if (!cache.has(trackKey))
            cacheTrack({ recordingsById })
        const affected = result => result?.sourceIds.some(id => aliases.has(id))
        if (affected(selected) || affected(heldSelection) || fallbacks.some(result => affected(result.selected)))
            reconsider(timedResult(), fallbacks, song ? group : null)
        return group.recordings
    }

    function searchNetease() {
        // A refusal ends this lookup's NetEase attempts. Only the refusing
        // endpoint cools down, so the next track can still use the other one.
        const api = /^https?:\/\/[^?#]+$/i.test(neteaseApi) && !coolingDown("netease-api") ? neteaseApi : ""
        lookupNetease(Match.searchTerms(target, artist), api)
    }

    function lookupNetease(terms: var, api: string, index = 0) {
        const url = api ? api + "/cloudsearch?type=1&limit=12&keywords="
            : "https://music.163.com/api/cloudsearch/pc?type=1&limit=12&s="
        readJson(api ? "netease-api" : "netease", url + encodeURIComponent(terms[index]), (data, blocked) => {
            if (blocked) {
                store.nextSource()
                return
            }
            const results = Match.list(data?.result?.songs || data?.data?.result?.songs)
            const songs = results.filter(song => song?.id).map(Match.netease).filter(song => /^\d+$/.test(song.id))
            for (const song of songs)
                store.linkRecordings(["ncmMusicId:" + song.id], song)
            const ranked = store.candidates(songs)
            if (ranked.length) {
                const unique = ranked.filter((song, i) => ranked.findIndex(item => item.id === song.id) === i)
                store.tryNetease(unique.slice(0, 2), api)
            } else if (index + 1 < terms.length && (data?.result || data?.data?.result)) {
                store.lookupNetease(terms, api, index + 1)
            } else if (api) {
                store.lookupNetease(terms, "")
            } else {
                store.nextSource()
            }
        }, api ? "" : "https://music.163.com/")
    }

    function tryNetease(songs: var, api: string) {
        if (!songs.length) {
            nextSource()
            return
        }
        const song = songs.shift()
        const recordings = recordingsById.get("ncmMusicId:" + song.id).recordings
        const confident = Match.confidence(target, recordings)
        const next = () => store.tryNetease(songs, api)
        if (confident === null || (!confident && lines.length)) {
            next()
            return
        }
        const urls = ["https://music.163.com/api/song/lyric/v1?id=" + song.id + "&lv=-1&kv=-1&tv=-1&rv=-1&yv=1"]
        const custom = api + "/lyric/new?id=" + song.id
        if (api)
            urls.unshift(custom)
        function attempt() {
            // The legacy endpoint only supplies line timing.
            const url = urls.shift() || "https://music.163.com/api/song/lyric?lv=1&id=" + song.id
            store.readJson(url === custom ? "netease-api" : "netease", url, (data, blocked) => {
                if (blocked) {
                    if (store.selected?.complete)
                        store.finish()
                    else
                        store.readAmll("ncmMusicId", song.id, () => store.nextSource())
                    return
                }
                const result = store.neteaseTracks(data)
                if (result)
                    result.sourceIds = ["ncmMusicId:" + song.id]
                if (result?.pure && !store.selected?.complete) {
                    if (!store.lines.length && Match.confidence(store.target, recordings)) {
                        store.pureRecordings = recordings.map(Match.recording)
                        store.updatePlain()
                        store.finish()
                    } else
                        next()
                } else if (store.offer(result, confident, recordings) || store.selected?.complete) {
                    store.finish()
                } else if (urls.length || (!store.lines.length && !url.includes("/lyric?"))) {
                    attempt()
                } else {
                    store.readAmll("ncmMusicId", song.id, next)
                }
            }, url.startsWith("https://music.163.com/") ? "https://music.163.com/" : "")
        }
        attempt()
    }

    function readAmll(field: string, id: string, next: var, searched = false) {
        const key = field + ":" + id
        const recordings = recordingsById.get(key)?.recordings || []
        const confident = Match.confidence(target, recordings)
        if (!id || coolingDown("amll") || probed.has(key) || confident === null || (!confident && selected?.confident)) {
            next()
            return
        }
        probed.add(key)
        readJson("amll", "https://api.amll.dev/v1/lyrics/get?" + field + "=" + encodeURIComponent(id), data => {
            const ttml = data?.status === 200 ? data.data?.lyrics : ""
            const found = typeof ttml === "string" ? store.sortedLines(Ttml.parseTtml(ttml)) : []
            if (Ttml.fits(found, store.duration, searched, store.lines)
                    && store.offer({ lines: found, sourceIds: [key], amll: true }, confident, recordings))
                store.finish()
            else
                next()
        })
    }

    // Skip IDs already probed. Only broaden after a successful response
    // without a usable match.
    function searchAmll(queries: var) {
        const done = () => store.nextSource()
        if (!queries.length || coolingDown("amll")) {
            done()
            return
        }
        readJson("amll", "https://api.amll.dev/v1/lyrics/search?" + queries.shift() + "&pageSize=12", data => {
            const items = data?.data?.items
            const untried = ref => !store.probed.has(ref.field + ":" + ref.id)
            // Link the whole page before ranking. A later upload may add a
            // constraint through a QQ mid or an ID we already probed.
            const uploads = Match.amllEntries(store.target, items)
            for (const upload of uploads)
                store.linkRecordings(upload.linkedIds)
            const entries = uploads.filter(entry => {
                const recordings = store.recordingsById.get(entry.linkedIds[0]).recordings
                entry.confident = Match.confidence(store.target, recordings)
                return entry.confident !== null && (entry.confident || !store.selected?.confident) && entry.ids.some(untried)
            })
            const match = Match.amll(store.target, entries.filter(entry => entry.confident))
                || Match.amll(store.target, entries.filter(entry => !entry.confident))
            if (match) {
                const [first, second] = match.ids.filter(untried)
                const retry = () => store.readAmll(second.field, second.id, done, true)
                store.readAmll(first.field, first.id, second ? retry : done, true)
            } else if (Array.isArray(items) && queries.length)
                store.searchAmll(queries)
            else
                done()
        })
    }

    function qqKeys(song: var): var {
        return [song.mid, song.id].filter(Boolean).map(id => "qqMusicId:" + id)
    }

    function qqCandidates(data: var): var {
        const songs = QQ.songs(data)
        // A translated name can arrive on a retry or later on this page.
        // Reconcile missing aliases before linking any hit rechecks the group.
        for (const song of songs) {
            if (!song.mid || !song.id)
                continue
            const group = recordingsById.get("qqMusicId:" + song.mid)
            const same = hit => hit.mid === song.mid && hit.id === song.id && hit.title === song.title
            const matches = songs.concat(group?.recordings || []).filter(same)
            const known = matches.find(hit => hit.titles?.length)
            if (!known)
                continue
            for (const hit of matches) {
                if (!hit.titles?.length)
                    hit.titles = known.titles
            }
        }
        for (const song of songs)
            linkRecordings(qqKeys(song), song)
        // A mid-only hit can still acquire missing credits and duration from QQ.
        const ranked = Match.rank(target, songs).filter(song =>
            !lines.length || !song.id || Match.confident(target, song))
        return ranked.filter((song, index) => ranked.findIndex(other =>
            (song.mid && song.mid === other.mid) || (song.id && song.id === other.id)) === index).slice(0, 2)
    }

    function searchQQ() {
        const done = () => store.nextSource()
        if (!leadArtist) {
            done()
            return
        }
        const referer = "https://y.qq.com/portal/player.html"
        const term = (target.title + " " + leadArtist).trim()
        readJson("qq", "https://u.y.qq.com/cgi-bin/musicu.fcg", (data, blocked) => {
            if (blocked) {
                done()
                return
            }
            const songs = store.qqCandidates(data)
            if (songs.length) {
                store.tryQQ(songs, done)
                return
            }
            store.readJson("qq", "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=" + store.query, box => {
                store.tryQQ(store.qqCandidates(box), done)
            }, referer)
        }, referer, QQ.searchBody(term))
    }

    function qqCredits(hit: var, detail: var): var {
        if (hit.mid !== detail.mid || (hit.id && hit.id !== detail.id))
            return hit.artists
        return Match.completeCredits(hit.artists, detail.artists, target.artists)
    }

    // Try a detail request only if filling missing singers alone could
    // confirm the entire group. Search credits cannot change cached hits.
    function canVerifyQQCredits(song: var, recordings: var): bool {
        return !!song.mid && Match.confident(target, song) && recordings.every(hit => {
            if (hit.mid === song.mid && hit.id && hit.id !== song.id)
                return false
            return Match.confident(target, Object.assign({}, hit, { artists: qqCredits(hit, song) }))
        })
    }

    function completeQQCredits(detail: var) {
        if (!Match.confident(target, detail))
            return
        for (const hit of recordingsById.get("qqMusicId:" + detail.mid).recordings)
            hit.artists = qqCredits(hit, detail)
    }

    function tentativeQQDetail(song: var, info: var, detail: var): bool {
        if (!detail) {
            // An ID-less reply can veto this request but cannot change the group.
            const partial = QQ.normalize(Object.assign({}, info, { mid: song.mid }), song)
            return Match.confident(target, partial)
        }
        if ((detail.mid && detail.mid !== song.mid) || (detail.id && detail.id !== song.id))
            return false
        // One matching ID constrains the original search pair. Keep the pair
        // on this evidence so a later full reply can verify sparse credits.
        const evidence = Object.assign({}, detail, { mid: song.mid, id: song.id })
        if (!evidence.artists.length)
            evidence.artists = song.artists
        return Match.confidence(target, linkRecordings(qqKeys(song), evidence)) !== null
    }

    function tryQQ(songs: var, done: var) {
        if (!songs.length) {
            done()
            return
        }
        let song = songs.shift()
        const recordings = linkRecordings(qqKeys(song))
        let confident = Match.confidence(target, recordings)
        const next = () => store.tryQQ(songs, done)
        // Missing singers can push a sparse hit below the cutoff when SMTC
        // supplies an album. Check whether detail alone could repair the group.
        const verifyCredits = !confident && !!song.id && canVerifyQQCredits(song, recordings)
        if (!verifyCredits && (confident === null || (!confident && song.id && lines.length))) {
            next()
            return
        }
        // Keep known IDs for AMLL even if QQ stops accepting requests.
        const byId = () => store.readAmll("qqMusicId", song.id, next)
        const amll = () => store.readAmll("qqMusicId", song.mid, byId)
        const limited = blocked => {
            if (!blocked)
                return false
            songs.length = 0
            if (store.selected?.complete)
                store.finish()
            else
                amll()
            return true
        }
        const referer = "https://y.qq.com/portal/player.html"
        const endpoint = "https://u.y.qq.com/cgi-bin/musicu.fcg"
        const legacy = () => {
            if (!song.mid) {
                amll()
                return
            }
            store.readJson("qq", "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?format=json&nobase64=1&songmid="
                + encodeURIComponent(song.mid), (data, blocked) => {
                    if (!limited(blocked))
                        store.acceptQQ(data, song, confident, amll, true)
                }, referer)
        }
        const nativeLyrics = () => store.readJson("qq", endpoint, (data, blocked) => {
            if (!limited(blocked))
                store.acceptQQ(QQ.result(data), song, confident, legacy)
        }, referer, QQ.lyricBody(song))
        if (song.id && !verifyCredits) {
            nativeLyrics()
            return
        }
        readJson("qq", endpoint, (data, blocked) => {
            if (limited(blocked))
                return
            const info = QQ.result(data)?.track_info
            const detail = QQ.normalize(info, {
                title: song.title, titles: song.titles, album: song.album, duration: song.duration
            })
            if (verifyCredits && (detail?.mid !== song.mid || detail.id !== song.id)) {
                const eligible = store.tentativeQQDetail(song, info, detail)
                if (confident === false && !store.lines.length && eligible)
                    nativeLyrics()
                else
                    next()
                return
            }
            if (detail?.mid === song.mid) {
                // Only explicit detail credits can fill earlier omissions.
                // Keep the search hits as independent duration and edition checks.
                if (detail.artists.length)
                    store.completeQQCredits(detail)
                else
                    detail.artists = song.artists
                confident = Match.confidence(store.target, store.linkRecordings(store.qqKeys(detail), detail))
                if (confident === null) {
                    next()
                    return
                }
                // A tentative detail can keep the original search ID pair
                // for QRC, but cannot grant a new numeric lookup to a mid.
                if (confident)
                    song = detail
                else if (!verifyCredits)
                    song = Object.assign({}, detail, { id: "" })
                if (song.id && (confident || !store.lines.length)) {
                    nativeLyrics()
                    return
                }
            }
            if (store.selected?.complete)
                store.finish()
            else if (!confident && store.lines.length)
                next()
            else
                legacy()
        }, referer, QQ.detailBody(song.mid))
    }

    function acceptQQ(data: var, song: var, confident: bool, next: var, legacy = false) {
        const parse = value => {
            let text = store.lyricText(value)
            if (legacy) {
                text = store.unescapeText(text)
                if (text && !text.includes("[")) {
                    try { text = Qt.atob(text) } catch (error) { return [] }
                }
            } else {
                text = Codec.qrc(text)
                const found = Native.parseQrc(text).lines
                if (found.length)
                    return store.sortedLines(found)
            }
            return store.parseLrc(text)
        }
        const found = parse(data?.lyric)
        const sourceIds = qqKeys(song)
        if (found.length)
            offer({ lines: found, translation: parse(data.trans), romanization: parse(data.roma),
                sourceIds }, confident, linkRecordings(sourceIds))
        if (selected?.complete)
            finish()
        else
            next()
    }

    function searchKugou() {
        const done = () => store.nextSource()
        const get = (url, accept) => store.readJson("kugou", url, (data, blocked) => {
            if (blocked)
                done()
            else
                accept(data)
        })
        const byHash = () => get(Kugou.searchUrl(store.target.title), data => {
            store.tryKugou(store.candidates(Kugou.songs(data)).slice(0, 2), get, done)
        })
        get(Kugou.keywordUrl(target), data => {
            store.tryKugou(store.candidates(Kugou.lyrics(data)).slice(0, 2), get, byHash)
        })
    }

    function tryKugou(songs: var, get: var, done: var) {
        const song = songs.shift()
        if (!song) {
            done()
            return
        }
        const next = () => store.tryKugou(songs, get, done)
        const confident = Match.confident(target, song)
        if (!confident && lines.length) {
            next()
            return
        }
        const download = candidate => {
            if (!candidate || store.probed.has("kugou:" + candidate.id)) {
                next()
                return
            }
            store.probed.add("kugou:" + candidate.id)
            const recordings = candidate.recording ? [song, candidate.recording] : [song]
            get(Kugou.downloadUrl(candidate, "krc"), data => {
                const text = Codec.krc(Kugou.content(data))
                const track = Native.parseKrc(text)
                // Some entries return ordinary LRC even for fmt=krc.
                track.lines = track.lines.length ? store.sortedLines(track.lines) : store.parseLrc(text)
                track.translation = store.sortedLines(track.translation)
                track.romanization = store.sortedLines(track.romanization)
                if (store.offer(track, confident, recordings))
                    store.finish()
                else if (store.lines.length)
                    next()
                else
                    get(Kugou.downloadUrl(candidate, "lrc"), fallback => {
                        const text = Codec.krc(Kugou.content(fallback))
                        if (store.offer({ lines: store.parseLrc(text) }, confident, recordings))
                            store.finish()
                        else
                            next()
                    })
            })
        }
        if (song.candidate)
            download(song.candidate)
        else
            get(Kugou.lyricUrl(song), data => download(Kugou.candidate(data, song, store.target, store.probed)))
    }

    function searchLrclib() {
        const params = "track_name=" + encodeURIComponent(target.title) + "&artist_name=" + encodeURIComponent(leadArtist)
        readJson("lrclib", "https://lrclib.net/api/search?" + params, data => {
            const songs = Match.list(data).filter(Boolean).map(item => ({
                title: item.trackName, artists: Match.credits(item.artistName), album: item.albumName,
                duration: Number(item.duration), synced: item.syncedLyrics, plain: item.plainLyrics
            }))
            const ranked = Match.rank(store.target, songs)
            for (const result of ranked) {
                const found = store.parseLrc(store.lyricText(result.synced))
                store.offer({ lines: found }, Match.confident(store.target, result), [result])
                if (store.lines.length) {
                    store.finish()
                    return
                }
            }
            const plain = ranked.find(result => typeof result.plain === "string" && result.plain.trim())
            if (plain) {
                store.plainFallback = { text: plain.plain.trim(), recording: Match.recording(plain) }
                // Kuwo can still be pending when the player corrects its duration.
                // Keep earlier recording evidence, but its timestamp cannot
                // cover this candidate until finish() replaces the entry.
                const cached = store.cache.get(store.trackKey)
                const entry = cached?.duration !== undefined && store.sameDuration(cached.duration)
                    ? cached : { duration: store.duration, fallbacks: store.fallbacks, recordingsById: store.recordingsById }
                entry.plainFallback = store.plainFallback
                entry.plainPendingDuration = store.duration
                store.cacheTrack(entry)
                store.updatePlain()
            }
            if (store.leadArtist)
                store.searchKuwo()
            else
                store.finish()
        })
    }

    // r.s sometimes returns single-quoted strings even with rformat=json.
    // Normalize only string delimiters and escapes, leaving validation to JSON.parse.
    function kuwoSearchJson(text: string): string {
        if (!text.includes("'"))
            return text
        return text.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, token => {
            if (token[0] === '"')
                return token
            const body = token.slice(1, -1).replace(/\\.|"/g, part =>
                part === "\\'" ? "'" : part === '"' ? '\\"' : part)
            return '"' + body + '"'
        })
    }

    function searchKuwo() {
        readJson("kuwo", "https://search.kuwo.cn/r.s?ft=music&itemset=web_2013&rformat=json&encoding=utf8&pn=0&rn=12&all="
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
            const confident = Match.confident(store.target, match)
            store.readJson("kuwo", "https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=" + match.id, lyric => {
                const found = Match.list(lyric?.data?.lrclist).filter(Boolean).map(line => ({
                    at: Number(line.time), words: store.unescapeText(String(line.lineLyric || "")).trim(),
                    timedUnits: [], characterUnits: []
                })).filter(line => Number.isFinite(line.at))
                store.offer({ lines: store.sortedLines(found) }, confident, [match])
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
            releaseHold()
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
