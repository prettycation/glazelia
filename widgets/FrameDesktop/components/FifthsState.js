.pragma library

function blend(value, target, dt, tau) {
    return value + (target - value) * (1 - Math.exp(-dt / tau))
}

function create() {
    return {
        time: 0, sinceSample: Infinity, playing: false, sample: null, bass: 0, activity: 0,
        nodes: Array.from({length: 12}, () => ({energy: 0, active: false, ring: 0, ripple: Infinity})),
        mask: 0, connections: [],
        beat: -1, beatAt: -Infinity, period: 0.5, locked: false, recentOnsets: [],
        scores: [], activityHistory: [], sides: 3, shapeStart: 0, candidate: 3, candidateCount: 0, previous: null
    }
}

function nextShape(sides, score) {
    if (sides === 3)
        return score >= 0.40 ? 4 : 3
    if (sides === 4)
        return score >= 0.68 ? 5 : score <= 0.30 ? 3 : 4
    return score <= 0.56 ? 4 : 5
}

function shapeActivity(state) {
    const average = state.scores.reduce((sum, value) => sum + value, 0) / state.scores.length
    const history = state.activityHistory
    history.push(average)
    if (history.length > 32)
        history.shift()

    // Track sustained contrast across the current music. A minimum range keeps
    // small fluctuations in a steady arrangement from driving shape changes.
    const ordered = history.slice().sort((a, b) => a - b)
    const last = ordered.length - 1
    const median = ordered[Math.floor(last / 2)]
    const center = history.length < 12 ? 0.54 : Math.max(0.40, Math.min(0.58, 0.54 + 0.90 * (median - 0.54)))
    const range = Math.max(0.22, ordered[Math.floor(last * 0.90)] - ordered[Math.floor(last * 0.10)])
    return Math.max(0, Math.min(1, 0.5 + (average - center) / range))
}


function acceptBeat(state) {
    state.beat += 1
    state.beatAt = state.time
    state.scores.push(state.activity)
    if (state.scores.length > 4)
        state.scores.shift()
    if (state.scores.length < 4)
        return

    const score = shapeActivity(state)
    const candidate = nextShape(state.sides, score)
    state.candidateCount = candidate === state.sides ? 0
        : candidate === state.candidate ? state.candidateCount + 1 : 1
    state.candidate = candidate
    const elapsed = state.beat - state.shapeStart
    if (state.candidateCount >= 3 && elapsed >= state.sides && elapsed % state.sides === 0) {
        state.previous = {sides: state.sides, vertex: 0, at: state.time, duration: state.period / 2}
        state.sides = candidate
        state.shapeStart = state.beat
        state.candidateCount = 0
    }
}

function onset(state, strength) {
    const now = state.time
    const history = state.recentOnsets
    history.push({time: now, strength: strength})
    while (now - history[0].time > 2.6)
        history.shift()

    if (state.beat < 0) {
        acceptBeat(state)
        return
    }

    const elapsed = now - state.beatAt
    if (elapsed < 0.26)
        return
    if (!state.locked) {
        if (elapsed <= 1.10)
            state.period = elapsed
        state.locked = elapsed <= 1.10
        acceptBeat(state)
        return
    }

    // A run of similarly strong, regularly spaced onsets can replace the old tempo.
    // Prefer the current pulse over isolated syncopations and weaker subdivisions.
    if (history.length >= 4 && (elapsed < 0.76 * state.period || elapsed > 1.24 * state.period)) {
        const recent = history.slice(-4)
        const intervals = recent.slice(1).map((entry, i) => entry.time - recent[i].time)
        const typical = intervals.reduce((sum, value) => sum + value, 0) / intervals.length
        const comparable = Math.min(...recent.map(entry => entry.strength)) >= 0.52
            * Math.max(...recent.map(entry => entry.strength))
        if (typical >= 0.28 && typical <= 1.05 && comparable
                && intervals.every(value => Math.abs(value - typical) < 0.075))
            state.period = typical
    }

    if (elapsed < 0.76 * state.period)
        return
    const measured = elapsed / Math.max(1, Math.round(elapsed / state.period))
    if (Math.abs(measured - state.period) < 0.26 * state.period)
        state.period += 0.21 * (measured - state.period)
    if (elapsed > 2.2 * state.period)
        state.locked = false
    acceptBeat(state)
}

function receive(state, sample) {
    state.sinceSample = 0
    state.sample = sample
    if (sample && sample.playing && sample.onset > 0)
        onset(state, sample.onset)
}

function advance(state, dt) {
    state.time += dt
    state.sinceSample += dt
    const sample = state.sinceSample < 0.38 ? state.sample : null
    const playing = !!sample && sample.playing
    if (!playing && state.playing) {
        state.beatAt = -Infinity
        state.locked = false
        state.recentOnsets.length = 0
        state.scores.length = 0
        state.activityHistory.length = 0
        state.candidateCount = 0
    }
    state.playing = playing
    state.bass = blend(state.bass, playing ? sample.bass : 0, dt, sample && sample.bass > state.bass ? 0.055 : 0.19)
    state.activity = blend(state.activity, playing ? sample.activity : 0, dt, 0.31)

    const peak = playing ? Math.max(1e-8, ...sample.chroma) : 1
    let mask = 0
    for (let pitch = 0; pitch < 12; pitch++) {
        const node = state.nodes[pitch]
        const target = playing ? sample.chroma[pitch] / peak : 0
        node.energy = blend(node.energy, target, dt, target > node.energy ? 0.04 : 0.20)
        const active = node.energy >= (node.active ? 0.20 : 0.32)
        node.ripple += dt
        if (active && !node.active)
            node.ripple = 0
        node.active = active
        node.ring = blend(node.ring, active ? 1 : 0, dt, active ? 0.045 : 0.18)
        if (active)
            mask |= 1 << pitch
    }

    if (mask !== state.mask) {
        if (mask && !state.connections.some(layer => layer.mask === mask))
            state.connections.push({mask: mask, opacity: 0})
        state.mask = mask
    }
    for (const layer of state.connections)
        layer.opacity = blend(layer.opacity, layer.mask === mask ? 1 : 0, dt, 0.10)
    state.connections = state.connections.filter(layer => layer.mask === mask || layer.opacity > 0.02).slice(-6)
    if (state.previous && state.time - state.previous.at >= state.previous.duration)
        state.previous = null
}

function beatPhase(state) {
    return Math.min(1, (state.time - state.beatAt) / state.period)
}
