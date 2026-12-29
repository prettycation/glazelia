// lwm emits complete replacements split across JSON lines. Only a matching
// end frame can make a snapshot visible to a bar.
function empty() {
    return { session: "", revision: -1, workspaces: [], windows: [] }
}

function validIndex(index) {
    return Number.isInteger(index) && index >= 0 && index < 9
}

function addRecord(batch, row) {
    const device = row.monitor_device_name
    if (typeof device !== "string" || !device)
        throw new Error("Missing monitor device name")
    if (row.kind === "monitor") {
        if (batch.monitors.has(device) || !validIndex(row.active_workspace_index))
            throw new Error("Invalid monitor")
        batch.monitors.set(device, row.active_workspace_index)
        return
    }

    const index = row.workspace_index
    if (!validIndex(index))
        throw new Error("Invalid workspace index")
    // Device names are returned verbatim to lwm. The index alone is ambiguous.
    const id = device + ":" + index
    if (row.kind === "workspace") {
        if (batch.workspaces.has(id) || (row.name != null && typeof row.name !== "string"))
            throw new Error("Invalid workspace")
        batch.workspaces.set(id, { id, idx: index + 1, output: device, name: row.name || "" })
    } else if (row.kind === "window") {
        if (!Number.isSafeInteger(row.hwnd) || row.hwnd <= 0 || batch.windows.has(row.hwnd)
                || typeof row.is_floating !== "boolean" || typeof row.is_sticky !== "boolean")
            throw new Error("Invalid window ownership")
        // Sticky windows, like floating windows, have just one owner.
        batch.windows.set(row.hwnd, { id: row.hwnd, workspace_id: id, is_floating: row.is_floating })
    } else {
        throw new Error("Unknown workspace record")
    }
}

function finish(batch) {
    if (!batch.monitors.size || batch.workspaces.size !== batch.monitors.size * 9
            || (batch.focused != null && !batch.monitors.has(batch.focused)))
        throw new Error("Incomplete monitor state")
    const workspaces = Array.from(batch.workspaces.values())
    const windows = Array.from(batch.windows.values())
    for (const item of workspaces) {
        if (!batch.monitors.has(item.output))
            throw new Error("Workspace has no monitor")
        item.is_active = batch.monitors.get(item.output) === item.idx - 1
        item.is_focused = item.is_active && batch.focused === item.output
    }
    if (windows.some(item => !batch.workspaces.has(item.workspace_id)))
        throw new Error("Window has no workspace")
    return { session: batch.session, revision: batch.revision, workspaces, windows }
}

// Each connection owns its assembler. A reconnect can legitimately replay
// the same revision, or start again at zero after a daemon restart.
function assembler() {
    let batch = null
    let session = ""
    let revision = -1
    return function feed(event) {
        if (event.type === "heartbeat" && !batch)
            return null
        if (event.type === "workspace_snapshot_error" || event.type === "lagged")
            throw new Error(event.message || event.type)
        if (event.type === "workspace_snapshot_begin") {
            if (batch || event.protocol_version !== 4 || typeof event.session_id !== "string" || !event.session_id
                    || !Number.isSafeInteger(event.revision) || event.revision < 0
                    || (session === event.session_id && event.revision <= revision))
                throw new Error("Invalid workspace snapshot start")
            batch = { session: event.session_id, revision: event.revision, focused: event.focused_monitor_device_name,
                      monitors: new Map(), workspaces: new Map(), windows: new Map() }
            return null
        }
        if (!batch || event.revision !== batch.revision)
            throw new Error("Unexpected workspace snapshot revision")
        if (event.type === "workspace_snapshot_chunk") {
            if (!Array.isArray(event.records) || batch.windows.size + batch.workspaces.size
                    + batch.monitors.size + event.records.length > 100000)
                throw new Error("Invalid workspace snapshot chunk")
            for (const row of event.records)
                addRecord(batch, row)
            return null
        }
        if (event.type !== "workspace_snapshot_end")
            throw new Error("Unexpected workspace snapshot frame")
        const snapshot = finish(batch)
        session = batch.session
        revision = batch.revision
        batch = null
        return snapshot
    }
}

function workspaceCommand(cli, snapshot, id) {
    const item = snapshot.workspaces.find(w => w.id === id)
    return item ? [cli, "workspace", String(item.idx), "--monitor", item.output] : null
}
