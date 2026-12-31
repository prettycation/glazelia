const { test } = require("node:test")
const assert = require("node:assert/strict")
const { readFileSync } = require("node:fs")
const { join } = require("node:path")
const { runInNewContext } = require("node:vm")

// Run the singleton's JavaScript against in-memory files, without launching YASB or PowerShell.
const qml = readFileSync(join(__dirname, "../widgets/FrameWelcome/ThemeSettings.qml"), "utf8").replace(/\r\n/g, "\n")
const keys = qml.match(/property list<string> keys: (\[[\s\S]*?\n    \])/)[1]
const shortcuts = qml.match(/property var hotkeyDefaults: (\(\{[\s\S]*?\}\))/)[1]
const defaults = [...qml.matchAll(/^    property (?:string|bool|int|var) (\w+): (.+)$/gm)]
    .map(([, key, value]) => `var ${key} = ${value}`)
const functions = qml.match(/^    (?:function \w+\(.*|Component\.onCompleted: \{)[\s\S]*?\n    \}/gm)
    .join("\n").replace(/: (?:string|var|bool|int)\b/g, "").replace("Component.onCompleted:", "function init()")

function start(files, { writable = true, readback, file = "current" } = {}) {
    const writes = [], cleanups = [], warnings = []
    const state = {
        writes, cleanups, warnings, file,
        oldSettingsFile: "oldest", oldFile: "old", oldPinFile: "pin", oldSchemeFile: "scheme",
        check: { run() {} },
        console: { warn: (...args) => warnings.push(args.join(" ")) },
        removeOld: { run() { cleanups.push(this.command.at(-1)) } },
        FileStore: {
            exists: path => Object.hasOwn(files, path),
            read: path => path === file && writes.length && readback !== undefined ? readback : files[path] ?? "",
            resolve: path => "user's folder/" + path,
            write(path, text) {
                writes.push(path)
                if (writable) files[path] = text
                return writable
            }
        }
    }
    runInNewContext([`var keys = ${keys}`, `var hotkeyDefaults = ${shortcuts}`, ...defaults, functions].join("\n"), state)
    state.init()
    return state
}

test("merge in order and clean up only files that were migrated", () => {
    const files = {
        oldest: '{"units":"metric","clock":"24h"}',
        old: '{"units":"imperial","scheme":"scheme-smart","mediaPinned":false}',
        scheme: "scheme-vibrant light\r\n",
        pin: "true\n",
        current: '{"clock":"12h","schemeMode":"dark"}'
    }
    const state = start(files)
    assert.deepEqual(state.writes, ["current"])
    const saved = JSON.parse(files.current)
    assert.equal(saved.units, "imperial")
    assert.equal(saved.clock, "12h")
    assert.equal(saved.scheme, "scheme-vibrant")
    assert.equal(saved.schemeMode, "dark")
    assert.equal(saved.mediaPinned, true)
    assert.equal(state.cleanups.length, 1)
    assert.match(state.cleanups[0], /'user''s folder\/oldest', 'user''s folder\/old', 'user''s folder\/scheme', 'user''s folder\/pin'/)
    assert.doesNotMatch(state.cleanups[0], /current|holidays/)
})

test("a pin left over after cleanup cannot revert a newer choice", () => {
    const files = { pin: "true" }
    const state = start(files)
    assert.equal(state.mediaPinned, true)
    state.set("mediaPinned", false)
    assert.equal(start(files).mediaPinned, false)
    assert.equal(JSON.parse(files.current).mediaPinned, false)
})

test("an existing destination is no proof that the write succeeded or the data matches", () => {
    for (const options of [{ writable: false }, { readback: "" }, { readback: "{}" }]) {
        const state = start({ old: '{"resume":"old"}', current: "{}" }, options)
        assert.deepEqual(state.writes, ["current"])
        assert.deepEqual(state.cleanups, [])
        if (options.readback !== undefined) {
            state.set("resume", "guide")
            assert.deepEqual(state.writes, ["current"])
        }
    }
})

test("invalid inputs protect every file, including against later full saves", () => {
    for (const invalid of [
        { oldest: "" }, { old: "{" }, { old: "null" }, { old: "[]" }, { old: '{"favorites":null}' },
        { scheme: "" }, { scheme: "scheme-smart" }, { scheme: "scheme-smart bad" },
        { pin: "" }, { pin: "bad" }, { current: "" }, { current: "invalid input" }
    ]) {
        const files = { oldest: '{"units":"imperial"}', current: '{"clock":"24h"}', ...invalid }
        const state = start(files)
        if (!Object.hasOwn(invalid, "current")) assert.equal(state.clock, "24h")
        state.set("resume", "guide")
        assert.equal(state.resume, "guide")
        assert.deepEqual(state.writes, [], JSON.stringify(invalid))
        assert.deepEqual(state.cleanups, [])
        assert.ok(state.warnings.length)
        assert.doesNotMatch(state.warnings.join(" "), /invalid input/)
    }
})

test("no migration or no destination means no startup write or cleanup", () => {
    for (const state of [start({}), start({ current: "{}" }), start({ old: "{}" }, { file: "" })]) {
        assert.deepEqual(state.writes, [])
        assert.deepEqual(state.cleanups, [])
    }
})

test("migrate the old Wiri shortcut once and preserve subsequent custom choices", () => {
    const oldKey = readFileSync(join(__dirname, "../.github/test-wiri.ps1"), "utf8")
        .match(/wiriWallpapersHotkey = '([^']+)'/)[1]
    const files = { current: JSON.stringify({ wiriWallpapersHotkey: oldKey }) }
    const state = start(files)
    assert.equal(JSON.parse(files.current).wiriWallpapersHotkey, "alt+b")
    assert.equal(JSON.parse(files.current).wiriWallpaperShortcutMigrated, true)
    assert.deepEqual(state.cleanups, [])
    state.set("wiriWallpapersHotkey", oldKey)
    const again = start(files)
    assert.equal(again.wiriWallpapersHotkey, oldKey)
    assert.deepEqual(again.writes, [])
})
