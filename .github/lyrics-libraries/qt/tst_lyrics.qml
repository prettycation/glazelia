import QtQuick
import QtTest
import "Shared" as Shared

TestCase {
    name: "Lyrics"
    readonly property var store: Shared.LyricsStore

    function player(title, duration = 100, playing = true) {
        Shared.MediaStore.player = { available: true, title, artist: "Lyra", albumTitle: "", duration, playing }
        Shared.MediaStore.trackKey = "Lyra - " + title
    }

    function begin(title, provider) {
        gate("reset")
        store.readLxCache = false
        store.preferredSource = provider
        player(title)
        Shared.MediaStore.lyricsActive = true
    }

    function cleanup() {
        Shared.MediaStore.lyricsActive = false
        store.cancel()
        store.refreshTimer.stop()
        store.cache.clear()
        store.providerFailures.clear()
    }

    function checkTiming() {
        tryVerify(() => store.selected?.complete && !store.request && !store.lookupPending, 5000)
        compare(store.displayLines.length, 2)
        compare(store.dashboardLines.length, 2)
        for (let i = 0; i < 2; ++i) {
            const line = store.displayLines[i]
            const dashboard = store.dashboardLines[i]
            compare(line.words, i === 0 ? "甲乙" : "丙丁")
            compare(line.estimated, false)
            compare(line.at, i === 0 ? 1 : 80)
            compare(line.units.length, 2)
            compare(line.units[1].start, i === 0 ? 0.4 : 0.25)
            compare(dashboard.text, line.words)
            compare(dashboard.marks.length, 2)
            compare(dashboard.marks[1].offset, 1)
            compare(dashboard.marks[1].time, i === 0 ? 1.4 : 80.25)
        }
    }

    function test_qrc() {
        begin("Qrc", "qq")
        checkTiming()
        compare(gate("format").format, "qrc")
    }

    function test_krc() {
        begin("Krc", "kugou")
        checkTiming()
        compare(gate("format").format, "krc")
    }

    function test_yrc() {
        begin("Yrc", "netease")
        checkTiming()
        compare(gate("format").format, "yrc")
    }

    function test_durationRecovery() {
        begin("Recovery", "netease")
        checkTiming()
        player("Recovery", 103, false)
        tryVerify(() => store.waitingForPlayback && !store.displayLines.length, 3000)
        player("Recovery", 100, false)
        checkTiming()
        verify(!store.waitingForPlayback && !store.lookup.running)
    }

    function test_lateLineLyrics() {
        begin("Late", "qq")
        checkTiming()
        store.searchNetease()
        tryVerify(() => !store.request && store.fallbacks.length === 1, 3000)
        compare(store.fallbacks[0].lines[0].words, "逐行")
        checkTiming()
    }

    function gate(action) {
        const req = new XMLHttpRequest()
        req.open("GET", "@BASE@" + action)
        req.send()
        tryVerify(() => req.readyState === XMLHttpRequest.DONE, 5000)
        compare(req.status, 200)
        return JSON.parse(req.responseText)
    }

    function test_staleReply() {
        begin("Old", "netease")
        gate("pending")
        verify(store.request !== null)
        player("Fresh")
        checkTiming()
        gate("release")
        wait(100)
        // The interrupted lookup may retain recording IDs, never a finished lyric.
        compare(store.cache.get("Lyra - Old")?.at, undefined)
        compare(store.cache.get("Lyra - Old")?.selected, undefined)
        compare(store.cache.get("Lyra - Fresh").lines[0].words, "甲乙")
        checkTiming()
    }
}
