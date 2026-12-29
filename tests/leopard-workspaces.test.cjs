const { test } = require("node:test")
const assert = require("node:assert/strict")
const { readFileSync } = require("node:fs")
const { join } = require("node:path")

// QML imports plain JavaScript files without CommonJS exports.
function loadState(folder, names) {
    const file = join(__dirname, "../widgets/Shared", folder, "State.js")
    return new Function(readFileSync(file, "utf8") + "\nreturn { " + names + " }")()
}
const { assembler, workspaceCommand } = loadState("LeopardWM", "assembler, workspaceCommand")
const { project, resolveOutput, scrollTarget } = loadState("Wiri", "project, resolveOutput, scrollTarget")

const A = "\\\\.\\DISPLAY1", B = "\\\\.\\DISPLAY2"
const begin = { type: "workspace_snapshot_begin", protocol_version: 4,
    revision: 0, session_id: "a", focused_monitor_device_name: B }
const end = { type: "workspace_snapshot_end", revision: 0 }
const chunk = (...records) => ({ type: "workspace_snapshot_chunk", revision: 0, records })
const monitor = (device, active) => [
    { kind: "monitor", monitor_device_name: device, active_workspace_index: active, monitor_id: active + 1 },
    ...Array.from({ length: 9 }, (_, index) => ({ kind: "workspace", monitor_device_name: device,
        workspace_index: index, name: index === 1 ? "Code" : null }))
]
const win = (device, index, hwnd) => ({ kind: "window", monitor_device_name: device,
    workspace_index: index, hwnd, is_floating: true, is_sticky: true })
const first = chunk(...monitor(A, 0), win(A, 0, 101))
const second = chunk(...monitor(B, 1), win(B, 1, 201), win(B, 1, 202), win(B, 8, 299))
const frames = [begin, first, second, end]

test("publishes both monitors atomically and targets the exact device with 1-based indices", () => {
    const feed = assembler()
    for (const frame of [begin, first, second]) assert.equal(feed(frame), null)
    const state = feed(end)
    assert.equal(state.workspaces.length, 18)
    assert.equal(state.windows.length, 4)
    assert.equal(resolveOutput(state.workspaces, "unknown", B), "display2")
    assert.equal(resolveOutput(state.workspaces, "unknown", ""), "unknown")
    for (const device of [A, B]) {
        const rows = project(state, resolveOutput(state.workspaces, device.slice(4), ""), true, false, {}, [])
        assert.equal(rows.length, 9)
        assert.equal(rows[device === A ? 0 : 1].displayed, true)
        for (const n of [1, 9]) assert.deepEqual(workspaceCommand("lwm", state, rows[n - 1].id),
            ["lwm", "workspace", String(n), "--monitor", device])
    }
    assert.equal(workspaceCommand("lwm", state, "stale"), null)
})

test("uses HWND icons without duplicating sticky windows or crossing screens on scroll", () => {
    const state = frames.map(assembler()).at(-1)
    const native = [{ hwnd: 201, appId: "App", title: "Code", icon: "code.png" },
        { hwnd: 202, appId: "app", icon: "code.png" }]
    const rows = project(state, B, true, false, { enabledActive: true, hideDuplicates: true }, native)
    assert.equal(rows[1].displayName, "Code")
    assert.equal(rows[1].focused, true)
    assert.equal(rows[1].windowCount, 2)
    assert.deepEqual(rows[1].icons, [{ hwnd: 201, title: "Code", source: "code.png" }])
    assert.equal(rows[8].windowCount, 1)
    assert.equal(project(state, B, true, true, {}, []).length, 2)
    assert.equal(scrollTarget(rows, "display2", 120), rows[0].id)
    assert.equal(scrollTarget(rows, "display2", -120), rows[2].id)
})

test("an empty snapshot cannot mark the bar connected, but a monitor without focus is valid", () => {
    const noFocus = { ...begin, focused_monitor_device_name: null }
    assert.throws(() => [noFocus, end].map(assembler()), /Incomplete monitor state/)
    const state = [noFocus, first, end].map(assembler()).at(-1)
    assert.equal(state.workspaces.filter(item => item.is_active).length, 1)
    assert.equal(state.workspaces.some(item => item.is_focused), false)
})

test("rejects malformed, incomplete, duplicate and interrupted snapshots", () => {
    for (const bad of [
        [first], [begin, begin], [begin, first, end], [begin, second, second],
        [begin, second, { ...end, revision: 4 }], [begin, chunk(...monitor(B, 0).slice(0, -1)), end],
        [begin, second, chunk(win(B, 0, 201))], [begin, second, chunk(win(A, 0, 302)), end],
        [begin, second, { type: "lagged" }], [begin, { type: "workspace_snapshot_error" }]
    ]) assert.throws(() => bad.map(assembler()))
})

test("reconnect drops partial state, accepts replay and resets revisions on a new session", () => {
    const old = assembler()
    frames.forEach(old)
    assert.throws(() => old(begin))
    const interrupted = assembler()
    interrupted(begin)
    assert.equal(interrupted(first), null)
    const feed = assembler()
    const replay = [begin, second, end].map(feed).at(-1)
    assert.equal(replay.windows.length, 3)
    assert.equal(resolveOutput(replay.workspaces, "unknown", ""), "display2")
    assert.equal(frames.map(frame => feed({ ...frame, revision: 1 })).at(-1).windows.length, 4)
    const restarted = [{ ...begin, session_id: "b" }, second, end].map(feed).at(-1)
    assert.equal(restarted.session, "b")
    assert.equal(restarted.revision, 0)
})
