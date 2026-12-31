const { test } = require("node:test")
const assert = require("node:assert/strict")
const { spawnSync } = require("node:child_process")
const { readFileSync } = require("node:fs")
const { join } = require("node:path")

const read = path => readFileSync(join(__dirname, "..", path), "utf8")
const store = read("widgets/Shared/WallpaperColours.qml")
const guide = read("widgets/FrameWelcome/FrameWelcome.qml")
const watcher = read("widgets/FrameWallpaperSync/FrameWallpaperSync.qml")
const picker = read("widgets/FrameWallpapers/FrameWallpapers.qml")

// Run the actual QML functions with a Process that refuses overlapping runs, as YASB does.
function setup() {
    const files = {}, calls = [], later = []
    const ThemeSettings = {
        scheme: "smart", schemeMode: "dark", engine: "engine",
        set(key, value) { this[key] = value }
    }
    const colours = {
        engineFile: "stamp", engineConfig: "config", engineStamp: "", engineWallpapers: "",
        wallpaperFile: "primary", wallpaper: "", current: null, pending: null, retrying: false,
        generate: {
            running: false,
            run() {
                assert.equal(this.running, false)
                this.running = true
                calls.push(this.command)
            }
        },
        retry: {
            stop() { this.running = false },
            restart() { this.running = true }
        }
    }
    const scope = {
        colours, WallpaperColours: colours, ThemeSettings,
        FileStore: { read: path => files[path] ?? "", exists: path => path in files },
        WindowManagerStore: { colourArgs: ["-WiriMode", "off"] },
        localPath: () => "apply.ps1", Qt: { resolvedUrl: path => path, callLater: fn => later.push(fn) }
    }
    function bind(name, source) {
        const [, args, body] = source.match(new RegExp("function " + name + "\\(([^)]*)\\)(?:: \\w+)? \\{([\\s\\S]*?)\\n    \\}"))
        return new Function(...Object.keys(scope),
            "with (colours) { return function (" + args.replace(/: \w+/g, "") + ") {" + body + "} }")(...Object.values(scope))
    }
    for (const name of ["engineShown", "enginePreview", "sync", "request", "drain", "complete"])
        colours[name] = bind(name, store)
    return {
        files, calls, apply: bind("applyScheme", guide),
        poll: () => colours.sync("apply.ps1"),
        pick: path => colours.request("apply.ps1", ["-Image", path]),
        finish(success = true) {
            assert.equal(colours.generate.running, true)
            colours.complete(success)
            colours.generate.running = false
            later.splice(0).forEach(fn => fn())
        },
        retry() {
            if (!colours.retry.running) return
            colours.retry.stop()
            colours.drain(true)
        }
    }
}

test("the guide and primary watcher share the main screen path and keep preview hooks separate", () => {
    assert.match(watcher, /running: sync\.primary\s+triggeredOnStart: true\s+onTriggered: WallpaperColours\.sync\(sync\.script\)/)
    assert.match(picker, /if \(coversMain\)\s+WallpaperColours\.request\(themeScript, \["-Image", path\]\)/)
    const s = setup()
    s.files.primary = "C:\\Wall papers\\[1].jpg\r\n"
    s.poll()
    s.finish()
    s.poll()
    s.files.primary = "D:\\another.jpg"
    s.apply("tonal", "light")
    s.finish()
    s.poll()
    assert.deepEqual(s.calls.map(cmd => cmd.slice(-8)), [
        ["-Scheme", "smart", "-Mode", "dark", "-WiriMode", "off", "-PrimaryWallpaper", "C:\\Wall papers\\[1].jpg"],
        ["-Scheme", "tonal", "-Mode", "light", "-WiriMode", "off", "-PrimaryWallpaper", "D:\\another.jpg"]
    ])
})

test("a busy process keeps the latest selection and drops changes reverted before completion", () => {
    const s = setup()
    for (const path of ["a", "b", "a", "b", "c"]) {
        s.files.primary = path
        s.poll()
    }
    assert.equal(s.calls.length, 1)
    s.finish()
    s.files.primary = "d"
    s.poll()
    s.files.primary = "c"
    s.poll()
    s.finish()
    assert.deepEqual(s.calls.map(cmd => cmd.at(-1)), ["a", "c"])
})

test("failures retry once after a delay and a new request supersedes a failed selection", () => {
    const s = setup()
    s.files.primary = "a"
    s.poll()
    s.finish(false)
    s.poll()
    assert.equal(s.calls.length, 1)
    s.retry()
    s.finish(false)
    s.retry()
    s.poll()
    assert.equal(s.calls.length, 2)
    s.pick("b")
    s.pick("c")
    s.finish(false)
    s.finish(false)
    s.files.primary = "d"
    s.poll()
    s.finish()
    s.retry()
    assert.deepEqual(s.calls.map(cmd => cmd.at(-1)), ["a", "a", "b", "c", "d"])
})

test("Engine uses Monitor0 for both entry points and ignores override file churn until exit", () => {
    const s = setup()
    const selectedwallpapers = { Monitor0: { file: "main\\scene.pkg" }, Monitor1: { file: "other\\scene.pkg" } }
    s.files.config = JSON.stringify({ user: { general: { wallpaperconfig: { selectedwallpapers } } } })
    s.files.stamp = "1"
    s.files["main/project.json"] = JSON.stringify({ preview: "preview.png" })
    s.files["main/preview.png"] = ""
    s.files.primary = "WallpaperEngine1.jpg"
    s.poll()
    s.finish()
    s.files.primary = "WallpaperEngine2.jpg"
    s.poll()
    s.apply("tonal", "light")
    s.finish()
    s.files.stamp = ""
    s.files.primary = "back.jpg"
    s.poll()
    assert.deepEqual(s.calls.map(cmd => cmd.slice(-2)), [
        ["-Image", "main/preview.png"], ["-Image", "main/preview.png"], ["-PrimaryWallpaper", "back.jpg"]
    ])
})

test("apply.ps1 honours preview priority and falls back to the registry for missing files",
    { skip: process.platform !== "win32" }, () => {
        // Isolate the source selection so the test never writes desktop settings or runs matugen.
        const script = read("matugen/apply.ps1")
        const choose = script.match(/^\$wallpaper = [\s\S]*?(?=\r?\nif \(-not \$wallpaper\))/m)[0]
        const result = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
            "function Get-ItemProperty { @{ WallPaper = 'registry' } }\n" +
            "function Choose($PrimaryWallpaper, $Image) {\n" + choose + "\n$wallpaper\n}\n" +
            "Choose 'matugen/apply.ps1' 'preview'\nChoose 'matugen/apply.ps1'\nChoose 'missing.png'\nChoose ''"],
            { cwd: join(__dirname, ".."), encoding: "utf8" })
        assert.equal(result.status, 0, result.stderr)
        assert.deepEqual(result.stdout.trim().split(/\r?\n/), ["preview", "matugen/apply.ps1", "registry", "registry"])
        assert.match(script, /-Preview:\(\[bool\]\$Image\)/)
    })

test("missing matugen reports failure to the colour queue", { skip: process.platform !== "win32" }, () => {
    const lookup = read("matugen/apply.ps1").match(/^\$matugen = [\s\S]*?(?=^# config\.toml)/m)[0]
    const result = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
        "function Get-Command { return $null }\n$env:USERPROFILE = Join-Path $PWD 'missing-profile'\n" + lookup + "\nexit 0"],
        { encoding: "utf8" })
    assert.equal(result.status, 1)
    assert.match(result.stderr, /matugen executable not found/)
})
