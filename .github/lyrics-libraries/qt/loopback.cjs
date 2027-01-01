const assert = require('node:assert/strict')
const { spawn } = require('node:child_process')
const { once } = require('node:events')
const fs = require('node:fs')
const http = require('node:http')
const os = require('node:os')
const path = require('node:path')

const shared = path.resolve(__dirname, '../../../widgets/Shared')
const fixture = file => fs.readFileSync(path.join(__dirname, '../../fixtures', file), 'utf8').trim()
const qrc = '[1000,900]甲(1000,400)乙(1400,500)\n[80000,550]丙(80000,250)丁(80250,300)'
const krc = '[1000,900]<0,400,0>甲<400,500,0>乙\n[80000,550]<0,250,0>丙<250,300,0>丁'
const yrc = '[1000,900](1000,400,0)甲(1400,500,0)乙\n[80000,550](80000,250,0)丙(80250,300,0)丁'
const rpc = data => ({ code: 0, request: { code: 0, data } })

function providers(compressed) {
    const titles = ['Yrc', 'Recovery', 'Late', 'Old', 'Fresh']
    let recoveryRequests = 0
    let lastFormat
    let hold
    const pending = new Promise(resolve => { hold = resolve })

    return async (req, body, res) => {
        // The three fixtures share text and timings. Check the actual download
        // so a fallback cannot silently stand in for the provider under test.
        if (req.url === '/reset') {
            lastFormat = undefined
            return {}
        }
        if (req.url === '/format')
            return { format: lastFormat }
        // The test waits for the old lyric request, then releases it after the new track loads.
        if (req.url === '/pending') {
            await pending
            return {}
        }
        if (req.url === '/release') {
            const old = await pending
            old.end(JSON.stringify({ yrc: { lyric: yrc.replace('甲', '旧') } }))
            return {}
        }
        const { host, pathname, searchParams } = new URL(decodeURIComponent(req.url.slice(1)))
        switch (host + pathname) {
        case 'u.y.qq.com/cgi-bin/musicu.fcg': {
            const { method, param } = JSON.parse(body).request
            if (method === 'DoSearchForQQMusicLite') {
                const title = param.query.split(' ')[0]
                return rpc({ body: { item_song: [{ id: 21, mid: 'm21', title, singer: [{ name: 'Lyra' }], interval: 100 }] } })
            }
            assert.equal(method, 'GetPlayLyricInfo')
            assert.equal(param.songID, 21)
            lastFormat = 'qrc'
            return rpc({ lyric: compressed ? fixture('lyrics.qrc.hex') : qrc })
        }
        case 'krcs.kugou.com/search':
            return { status: 200, errcode: 200, candidates: [
                { id: 31, accesskey: 'aB3', singer: 'Lyra', song: 'Krc', duration: 100000 }
            ] }
        case 'lyrics.kugou.com/download':
            assert.equal(searchParams.get('id'), '31')
            assert.equal(searchParams.get('fmt'), 'krc')
            lastFormat = 'krc'
            return { status: 200, error_code: 0, contenttype: 1,
                content: compressed ? fixture('lyrics.krc.base64') : Buffer.from(krc).toString('base64') }
        case 'music.163.com/api/cloudsearch/pc': {
            const name = searchParams.get('s').split(' ')[0]
            const id = titles.indexOf(name) + 1
            assert.ok(id, 'Unexpected search for ' + name)
            if (name === 'Recovery')
                assert.equal(++recoveryRequests, 1, 'Recovery should use the cache')
            const dt = name === 'Recovery' ? 97000 : 100000
            return { result: { songs: [{ id, name, ar: [{ name: 'Lyra' }], dt }] } }
        }
        case 'music.163.com/api/song/lyric/v1': {
            const title = titles[Number(searchParams.get('id')) - 1]
            assert.ok(title)
            if (title === 'Old') {
                hold(res)
                return
            }
            if (title === 'Late')
                return { lrc: { lyric: '[00:01]逐行\n[01:20]歌词' } }
            lastFormat = 'yrc'
            return { yrc: { lyric: yrc } }
        }
        default:
            throw new Error('Unexpected request for ' + host + pathname)
        }
    }
}

function stage(dir, base) {
    for (const module of ['Shared', 'Yasb'])
        fs.cpSync(path.join(__dirname, module), path.join(dir, module), { recursive: true })
    const target = path.join(dir, 'Shared')
    fs.cpSync(path.join(shared, 'vendor'), path.join(target, 'vendor'), { recursive: true })
    for (const file of fs.readdirSync(shared).filter(name => /^Lyrics.*\.m?js$/.test(name)))
        fs.copyFileSync(path.join(shared, file), path.join(target, file))

    // Redirect the store's only transport in the temporary copy. Keep provider URLs
    // intact for endpoint selection, headers and query parsing.
    const store = fs.readFileSync(path.join(shared, 'LyricsStore.qml'), 'utf8')
    const open = 'xhr.open(body ? "POST" : "GET", url)'
    assert.equal(store.match(/new XMLHttpRequest/g)?.length, 1)
    assert.ok(store.includes(open), 'Update the loopback transport for LyricsStore')
    fs.writeFileSync(path.join(target, 'LyricsStore.qml'), store.replace(open,
        'xhr.open(body ? "POST" : "GET", "' + base + '" + encodeURIComponent(url))'))
    const test = fs.readFileSync(path.join(__dirname, 'tst_lyrics.qml'), 'utf8')
    fs.writeFileSync(path.join(dir, 'tst_lyrics.qml'), test.replaceAll('@BASE@', base))
}

async function run(compressed) {
    console.log('Testing', compressed ? 'compressed' : 'plain', 'lyrics')
    const route = providers(compressed)
    const failures = []
    const server = http.createServer(async (req, res) => {
        try {
            let body = ''
            for await (const chunk of req) body += chunk
            res.setHeader('Content-Type', 'application/json')
            const data = await route(req, body, res)
            if (data !== undefined)
                res.end(JSON.stringify(data))
        } catch (error) {
            failures.push(error)
            res.writeHead(500).end('{}')
        }
    })
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'glazelia-lyrics-'))
    try {
        server.listen(0, '127.0.0.1')
        await once(server, 'listening')
        stage(dir, 'http://127.0.0.1:' + server.address().port + '/')
        const runner = process.argv[2] || 'qmltestrunner'
        const log = path.join(dir, 'results.txt')
        const child = spawn(runner, ['-platform', 'offscreen', '-input', path.join(dir, 'tst_lyrics.qml'),
            '-import', dir, '-o', log + ',txt'], { stdio: 'inherit', timeout: 45000, windowsHide: true })
        const [code, signal] = await once(child, 'close')
        if (fs.existsSync(log))
            console.log(fs.readFileSync(log, 'utf8'))
        if (failures.length)
            throw new AggregateError(failures, 'Loopback request failed')
        assert.equal(code, 0, 'qmltestrunner failed with ' + (signal || code))
    } finally {
        server.close()
        server.closeAllConnections()
        fs.rmSync(dir, { recursive: true, force: true })
    }
}

run(true).then(() => run(false)).catch(error => {
    console.error(error)
    process.exitCode = 1
})
