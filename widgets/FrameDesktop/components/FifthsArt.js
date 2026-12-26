.pragma library

const tau = Math.PI * 2
const order = [0, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10, 5]
const names = ["C", "G", "D", "A", "E", "B", "F♯", "D♭", "A♭", "E♭", "B♭", "F"]
const angles = order.map((_, i) => i * tau / 12)

function polar(radius, angle) {
    return [radius * Math.sin(angle), -radius * Math.cos(angle)]
}

const noteRadius = 0.58
const positions = angles.map(angle => polar(noteRadius, angle))
const ticks = angles.map(angle => [polar(0.71, angle), polar(0.76, angle)])
const labels = angles.map(angle => polar(0.87, angle))
const vertices = [3, 4, 5].map(sides => Array.from({length: sides}, (_, i) => polar(1, i * tau / sides)))

function path(ctx, points, closed) {
    ctx.beginPath()
    ctx.moveTo(...points[0])
    for (let i = 1; i < points.length; i++)
        ctx.lineTo(...points[i])
    if (closed)
        ctx.closePath()
}

function dot(ctx, point, radius, color, alpha) {
    ctx.beginPath()
    ctx.arc(point[0], point[1], radius, 0, tau)
    ctx.fillStyle = color
    ctx.globalAlpha = alpha
    ctx.fill()
}

function ring(ctx, point, radius, color, alpha, width, dashes) {
    ctx.beginPath()
    ctx.arc(point[0], point[1], radius, 0, tau)
    ctx.lineWidth = width
    ctx.strokeStyle = color
    ctx.globalAlpha = alpha
    if (dashes)
        ctx.setLineDash(dashes)
    ctx.stroke()
    if (dashes)
        ctx.setLineDash([])
}

function outer(ctx, state, palette, sides, vertex, phase, opacity) {
    const radius = 1 + 0.045 * state.bass
    const points = vertices[sides - 3].map(point => [point[0] * radius, point[1] * radius])
    const decay = phase < 1 ? Math.exp(-5 * phase) : 0
    path(ctx, points, true)
    ctx.lineWidth = 0.009 + 0.006 * decay
    ctx.strokeStyle = palette.outer
    ctx.globalAlpha = opacity * (0.78 + 0.16 * decay)
    ctx.stroke()

    points.forEach(point => dot(ctx, point, 0.016, palette.beat, opacity * 0.78))
    if (decay > 0) {
        const point = points[vertex]
        dot(ctx, point, 0.016 + 0.032 * decay, palette.beat, opacity)
        ring(ctx, point, 0.045 + 0.055 * phase, palette.beat, opacity * decay, 0.007)
        ring(ctx, point, 0.065 + 0.055 * phase, palette.beat, opacity * decay * 0.4, 0.006)
    }
}

function references(ctx, palette) {
    ring(ctx, [0, 0], noteRadius, palette.reference, 0.76, 0.005, [0.015, 0.015])
    ring(ctx, [0, 0], 0.34, palette.reference, 0.53, 0.005)
    ctx.strokeStyle = palette.reference
    ctx.globalAlpha = 0.78
    ctx.lineWidth = 0.005
    ctx.beginPath()
    ticks.forEach(tick => {
        ctx.moveTo(...tick[0])
        ctx.lineTo(...tick[1])
    })
    ctx.moveTo(-0.018, 0)
    ctx.lineTo(0.018, 0)
    ctx.moveTo(0, -0.018)
    ctx.lineTo(0, 0.018)
    ctx.stroke()
}

function harmonic(ctx, state, palette) {
    for (const layer of state.connections) {
        const points = positions.filter((_, i) => (layer.mask & (1 << order[i])) !== 0)
        if (points.length < 2)
            continue
        const closed = points.length > 2
        path(ctx, points, closed)
        if (closed) {
            ctx.fillStyle = palette.fill
            ctx.globalAlpha = 0.28 * layer.opacity
            ctx.fill()
        }
        ctx.strokeStyle = palette.harmonic
        ctx.lineWidth = 0.009
        ctx.globalAlpha = 0.91 * layer.opacity
        ctx.stroke()
    }
}

function nodes(ctx, state, palette) {
    positions.forEach((point, i) => {
        const node = state.nodes[order[i]]
        const energy = node.energy
        if (energy > 0.015) {
            path(ctx, ticks[i], false)
            ctx.lineWidth = 0.008 + 0.014 * energy
            ctx.strokeStyle = palette.node
            ctx.globalAlpha = Math.min(0.90, energy * 1.6)
            ctx.stroke()
        }
        dot(ctx, point, 0.010 + 0.032 * energy, palette.node, 0.72 + 0.28 * energy)
        if (node.ring > 0.015) {
            ring(ctx, point, 0.035 + 0.035 * energy, palette.node, 0.83 * node.ring, 0.007)
            ring(ctx, point, 0.055 + 0.035 * energy, palette.node, 0.58 * node.ring, 0.006, [0.012, 0.010])
        }
        if (node.ripple < 0.50) {
            const fade = (1 - node.ripple / 0.50) ** 2
            ring(ctx, point, 0.045 + 0.075 * (1 - fade), palette.node, 0.80 * fade, 0.007)
        }
    })
}

function draw(ctx, width, height, state, palette, phase) {
    ctx.reset()
    const radius = Math.min(width, height) * 0.427
    if (radius < 1)
        return

    // Use pixel-sized text and a transform for the reference geometry.
    ctx.save()
    ctx.translate(width / 2, height / 2)
    ctx.scale(radius, radius)
    ctx.lineJoin = "round"
    ctx.lineCap = "round"
    references(ctx, palette)
    const transition = state.previous
    let opacity = 1
    if (transition) {
        const p = Math.min(1, (state.time - transition.at) / transition.duration)
        opacity = p * p * (3 - 2 * p)
        outer(ctx, state, palette, transition.sides, transition.vertex, phase, 1 - opacity)
    }
    const vertex = Math.max(0, (state.beat - state.shapeStart) % state.sides)
    outer(ctx, state, palette, state.sides, vertex, phase, opacity)
    harmonic(ctx, state, palette)
    nodes(ctx, state, palette)
    ctx.restore()

    ctx.globalAlpha = 0.99
    ctx.fillStyle = palette.label
    ctx.font = Math.max(9, Math.round(radius * 0.093)) + "px sans-serif"
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    labels.forEach((point, index) => ctx.fillText(names[index],
        width / 2 + radius * point[0], height / 2 + radius * point[1]))
}
