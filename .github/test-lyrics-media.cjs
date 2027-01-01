const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

// Drive the shared clock and the actual position signal handler at the lyric polling interval.
const qml = fs.readFileSync(path.join(__dirname, '../widgets/Shared/MediaStore.qml'), 'utf8')
const clock = qml.slice(qml.indexOf('    function estimate()'), qml.indexOf('    onTrackKeyChanged:'))
const signals = qml.slice(qml.indexOf('        function onPlayingChanged()'), qml.indexOf('    readonly property Timer clock:'))
function playback() {
    let now = 0
    const player = { playing: true, duration: 180, position: 97.84 }
    const s = vm.createContext({ Date: { now: () => now }, player })
    s.store = s
    vm.runInContext(clock.replace(/: real\b/g, '') + signals.slice(0, signals.lastIndexOf('}')), s)
    s.anchor(player.position)
    s.sample = position => {
        now += 250
        player.position = position
        s.onPositionChanged()
        return Number(s.estimate().toFixed(3))
    }
    return s
}

test('a sustained one-second backward seek in the player resets the shared playhead', () => {
    const s = playback()
    assert.equal(s.sample(96.84), 98.09)
    assert.equal(s.sample(97.09), 97.09)
    assert.equal(s.playhead, 97.09)
    assert.equal(s.sample(97.34), 97.34)
})

test('a single late sample, inconsistent offsets and small jitter leave interpolation intact', () => {
    const s = playback()
    assert.equal(s.sample(97.09), 98.09)
    assert.equal(s.sample(98.34), 98.34)
    assert.equal(s.sample(97.59), 98.59)
    assert.equal(s.sample(98.30), 98.84)
    assert.equal(s.sample(98.94), 99.09)
    assert.equal(s.sample(99.19), 99.34)
})

test('pause, track changes and large or forward seeks reset pending backward corrections', () => {
    const s = playback()
    s.sample(97.09)
    s.player.playing = false
    s.onPlayingChanged()
    assert.equal(s.sample(93), 93)
    s.player.playing = true
    s.onPlayingChanged()
    assert.equal(s.sample(92.25), 93.25)
    s.anchor(12)
    assert.equal(s.sample(11.25), 12.25)
    assert.equal(s.sample(8), 8)
    assert.equal(s.sample(7.25), 8.25)
    assert.equal(s.sample(9), 9)
    assert.equal(s.sample(8.25), 9.25)
})
