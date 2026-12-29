const { test } = require("node:test")
const assert = require("node:assert/strict")
const { readFileSync } = require("node:fs")
const { join } = require("node:path")

const read = path => readFileSync(join(__dirname, "../widgets", path), "utf8")
const store = read("Shared/WindowManagerStore.qml")
const guide = read("FrameWelcome/FrameWelcome.qml")
const settings = read("FrameWelcome/ThemeSettings.qml")
const picker = read("FrameWallpapers/FrameWallpapers.qml")

// Exercise the JavaScript bindings and key handler without registering desktop shortcuts.
function evaluate(expression, scope = {}) {
    return new Function(...Object.keys(scope), "return (" + expression + ")")(...Object.values(scope))
}

function shortcuts(selected, ThemeSettings) {
    const state = { selected, ThemeSettings }
    for (const field of ["wallpapersHotkeySetting", "sessionHotkeySetting", "wallpapersHotkey", "sessionHotkey"]) {
        const expression = store.match(new RegExp("property string " + field + ": (.+)"))[1]
        state[field] = evaluate(expression, state)
    }
    const model = guide.match(/property var shortcuts: (\[[\s\S]*?\n    \])/)[1]
    const fields = evaluate(model, { WindowManagerStore: state, qsTr: s => s }).map(row => row.key)
    return { fields, wallpaper: state.wallpapersHotkey, session: state.sessionHotkey }
}

test("the picker and settings use the same shortcuts when switching managers", () => {
    const defaults = evaluate(settings.match(/property var hotkeyDefaults: (\(\{[\s\S]*?\}\))/)[1])
    assert.match(picker, /property string hotkey: WindowManagerStore\.wallpapersHotkey/)
    for (const [manager, wallpaper, session] of [
        ["glazewm", "wallpapersHotkey", "sessionHotkey"],
        ["wiri", "wiriWallpapersHotkey", "wiriSessionHotkey"],
        ["leopardwm", "wallpapersHotkey", "wiriSessionHotkey"]
    ]) {
        const { fields } = shortcuts(manager, defaults)
        assert.deepEqual(fields, [wallpaper, session, "dashboardHotkey"])
        const edited = { ...defaults, [fields[0]]: "ctrl+g", [fields[1]]: "" }
        assert.deepEqual(shortcuts(manager, edited), { fields, wallpaper: "ctrl+g", session: "" })
    }
    const current = shortcuts("leopardwm", defaults)
    assert.equal(current.wallpaper, "alt+b")
    assert.notEqual(current.session, "alt+shift+u")
})

test("plain H/L follow the arrows only in the picker's navigation item", () => {
    assert.match(picker, /id: keys\s+focus: true\s+Keys.onPressed: event => picker.keyPressed\(event\)/)
    const body = picker.match(/function keyPressed\(event: var\) \{([\s\S]*?)\n    \}/)[1]
    const Qt = { Key_H: 72, Key_L: 76, Key_Left: 16777234, Key_Right: 16777236, NoModifier: 0 }
    const steps = []
    const press = evaluate("event => {" + body + "}", { Qt, layout: "slices", step: by => steps.push(by) })
    for (const [key, modifiers, expected] of [
        [Qt.Key_H, 0, -1], [Qt.Key_L, 0, 1], [Qt.Key_Left, 0, -1], [Qt.Key_Right, 0, 1],
        [Qt.Key_H, 1, null], [Qt.Key_L, 2, null], [Qt.Key_Left, 1, -1], [Qt.Key_Right, 2, 1]
    ]) {
        const event = { key, modifiers, accepted: false }
        press(event)
        assert.equal(event.accepted, expected !== null)
        assert.deepEqual(steps.splice(0), expected === null ? [] : [expected])
    }
})
