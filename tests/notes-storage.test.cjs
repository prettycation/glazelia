const { test } = require("node:test")
const assert = require("node:assert/strict")
const { readFileSync } = require("node:fs")
const { join } = require("node:path")
const vm = require("node:vm")

const read = file => readFileSync(join(__dirname, "../widgets/FrameNotes", file), "utf8")
const NoteFiles = {}
vm.runInNewContext('function qsTr(s) { return s }\nString.prototype.arg = function(v) { return this.replace(/%\\d/, v) }\n'
    + read("NoteFiles.js"), NoteFiles)

function model() {
    const rows = []
    return {
        get count() { return rows.length },
        get: index => rows[index],
        clear() { rows.length = 0 },
        append: items => rows.push(...[items].flat()),
        insert: (index, item) => rows.splice(index, 0, item)
    }
}

// Run the store methods with in-memory files, list models and a manual save timer.
function store(name, files) {
    const context = {
        NoteFiles, files, writes: [], defaultPath: "current", _filePath: "", _pinnedCount: 0, _readFailed: false,
        notes: model(), openTasks: model(), doneTasks: model(),
        get count() { return this.openTasks.count + this.doneTasks.count },
        groups: ["overdue", "today", "upcoming", "none"], _today: "2026-01-01",
        _saveTimer: { running: false, restart() { this.running = true }, stop() { this.running = false } },
        console: { warn() {} },
        FileStore: {
            exists: path => Object.hasOwn(files, path),
            resolve: path => path,
            read: path => files[path] ?? "",
            write(path, value) {
                context.writes.push(path)
                files[path] = value
                return true
            }
        }
    }
    const file = name + "Store.qml"
    const methods = read(file).match(/^    function .*?^    \}/gms)
    const code = methods.map(method => method.replace(/^.*\{/, signature =>
        signature.replace(/: \w+(<var>)?/g, ""))).join("\n")
    vm.runInNewContext(code, context, { filename: file })
    context._tick = () => {}
    return context
}

function assertProtected(s) {
    assert.equal(s._readFailed, true)
    assert.ok(s._error)
    s.use("") // Another bar opens the same singleton.
    s.add("new entry")
    assert.equal(s._saveTimer.running, false)
    s.save()
    assert.deepEqual(s.writes, [])
}

for (const [name, key, file] of [["Notes", "notes", "notes"], ["Todo", "tasks", "todo"]]) {
    const legacy = "%LOCALAPPDATA%/YASB/amnweb." + file + ".json"
    const original = JSON.stringify({ version: 1, [key]: [{ uid: "1", text: "original", due: "", created: 1 }] })

    test(name + " copies valid legacy data once, retains the original and prefers later edits", () => {
        const s = store(name, { [legacy]: original })
        s.use("")
        assert.deepEqual(s.writes, ["current"])
        assert.equal(s.files.current, original)
        s.add("edit")
        s.save()
        assert.equal(s.files[legacy], original)
        const reopened = store(name, s.files)
        reopened.use("")
        assert.deepEqual(reopened.writes, [])
        assert.equal(reopened._readFailed, false)
        const model = key === "notes" ? reopened.notes : reopened.openTasks
        assert.equal(model.count, 2)
        assert.equal(model.get(1).text, "original")
    })

    test(name + " never copies empty, malformed or incompatible legacy data", () => {
        for (const raw of ["", "  ", "private text", "{}", JSON.stringify({ [key]: [null] })]) {
            const s = store(name, { [legacy]: raw })
            s.use("")
            assertProtected(s)
            assert.ok(s._error.includes(legacy))
            assert.doesNotMatch(s._error, /private text/)
            assert.deepEqual(s.files, { [legacy]: raw })
        }
    })

    test(name + " never overwrites a destination created while reading the legacy file", () => {
        const s = store(name, { [legacy]: original })
        const empty = JSON.stringify({ [key]: [] })
        s.FileStore.read = path => {
            if (path === legacy)
                s.files.current = empty
            return s.files[path] ?? ""
        }
        s.use("")
        assertProtected(s)
        assert.equal(s.files.current, empty)
        const reopened = store(name, s.files)
        reopened.use("")
        assert.equal(reopened._readFailed, false)
        assert.deepEqual(reopened.writes, [])
    })

    test(name + " keeps saves blocked after a failed copy or read-back mismatch", () => {
        for (const result of [false, true]) {
            const s = store(name, { [legacy]: original })
            let attempts = 0
            s.FileStore.write = () => { attempts++; return result }
            s.use("")
            assertProtected(s)
            assert.equal(attempts, 1)
            assert.equal(s.files[legacy], original)
        }
    })

    test(name + " never replaces an existing file that reads empty, even with pending rows", () => {
        for (const raw of ["", " \n"]) {
            const s = store(name, { current: original, [legacy]: original })
            s.FileStore.read = path => path === "current" ? raw : s.files[path]
            s.add("pending")
            s._saveTimer.stop()
            s.use("")
            assertProtected(s)
            assert.equal(s.files.current, original)
        }
    })

    test(name + " can create a new file without importing legacy data into a custom path", () => {
        for (const path of ["", "custom"]) {
            const s = store(name, path ? { [legacy]: original } : {})
            s.use(path)
            s.add("first")
            assert.equal(s._saveTimer.running, true)
            s.save()
            assert.deepEqual(s.writes, [path || "current"])
            assert.deepEqual(JSON.parse(s.files[path || "current"])[key].map(row => row.text), ["first"])
        }
    })
}
