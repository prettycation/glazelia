const assert = require('node:assert/strict')
const { execFileSync, spawnSync } = require('node:child_process')
const { createHash } = require('node:crypto')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')

const vendor = path.resolve(__dirname, '../../widgets/Shared/vendor')
const lock = path.join(__dirname, 'sources.json')
const registry = 'https://registry.npmjs.org/'
const repo = 'MakcRe/KuGouMusicApi'
const lf = text => text.replace(/\r\n/g, '\n')

async function get(url) {
    const response = await fetch(url, { redirect: 'error', signal: AbortSignal.timeout(30000) })
    if (!response.ok) throw Error(url + ' returned HTTP ' + response.status)
    return response
}

function newest(metadata, pin) {
    const [major] = pin.version.split('.')
    const versions = Object.keys(metadata.versions).filter(version =>
        /^\d+\.\d+\.\d+$/.test(version) && version.split('.')[0] === major &&
        !metadata.versions[version].deprecated)
    const version = [...versions, pin.version].sort((a, b) =>
        a.localeCompare(b, 'en', { numeric: true })).at(-1)
    if (version === pin.version) return pin
    return { version, integrity: metadata.versions[version].dist.integrity }
}

function unpack(bytes, name, pin) {
    const digest = createHash('sha512').update(bytes).digest('base64')
    assert.equal('sha512-' + digest, pin.integrity, name + ' archive integrity mismatch')
    // Read named members to stdout without installing packages or running their scripts.
    const read = file => lf(execFileSync('tar', ['-xOzf', '-', 'package/' + file],
        { input: bytes, encoding: 'utf8' }))
    const info = JSON.parse(read('package.json'))
    assert.equal(info.name, name)
    assert.equal(info.version, pin.version)
    assert.equal(info.license, name === 'pako' ? '(MIT AND Zlib)' : 'MIT')
    const licenses = [read('LICENSE').trim()]
    if (name === 'pako') {
        const header = read('lib/zlib/inflate.js').split('\n\n')[1]
        assert.match(header, /^\/\/ \(C\) 1995-2013/)
        licenses.push(header.replace(/^\/\/ ?/gm, '').trim())
    }
    const file = name === 'pako' ? 'dist/pako_inflate.min.js' : 'dist/qrc_codec.mjs'
    return { source: read(file), licenses }
}

async function npmSource(name, pin) {
    const response = await get(registry + name + '/-/' + name + '-' + pin.version + '.tgz')
    return unpack(Buffer.from(await response.arrayBuffer()), name, pin)
}

function extractKugou(text) {
    const matches = [...lf(text).matchAll(/^const decodeLyrics = \(val\) => \{\n[\s\S]*?^\};$/gm)]
    assert.equal(matches.length, 1, 'Review the KuGou decodeLyrics boundary')
    const { 0: source, index, input } = matches[0]
    const first = input.slice(0, index).split('\n').length
    const last = first + source.split('\n').length - 1
    return { source: source + '\n', lines: '#L' + first + '-L' + last }
}

async function kugouSource(sha) {
    assert.match(sha, /^[0-9a-f]{40}$/)
    const read = async file => (await get('https://raw.githubusercontent.com/' + repo +
        '/' + sha + '/' + file)).text()
    const [util, license] = await Promise.all([read('util/util.js'), read('LICENSE')])
    return { ...extractKugou(util), licenses: [lf(license).trim()] }
}

// The locked release is the common ancestor of the Qt edits and the new release.
function merge(local, base, next) {
    if (next === base) return local
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lyrics-'))
    try {
        fs.writeFileSync(path.join(dir, 'qt'), local)
        fs.writeFileSync(path.join(dir, 'base'), base)
        fs.writeFileSync(path.join(dir, 'upstream'), next)
        const result = spawnSync('git', ['merge-file', '-p', 'qt', 'base', 'upstream'],
            { cwd: dir, encoding: 'utf8' })
        if (result.error) throw result.error
        assert.equal(result.status, 0, 'Upstream overlaps Qt edits. Port the changes manually.')
        assert.notEqual(result.stdout, local, 'Upstream change was lost in Qt edits')
        return result.stdout
    } finally {
        fs.rmSync(dir, { recursive: true, force: true })
    }
}

function checkLicenses(notice, current, next) {
    assert.deepEqual(next, current, 'License text changed. Review NOTICE.md manually.')
    for (const license of current) {
        assert(license && notice.includes('\n\n' + license + '\n'), 'Missing license in NOTICE.md')
    }
}

function pako(version, source) {
    return '// pako ' + version + ', inflate build. Use local exports in Qt. See NOTICE.md.\n' +
        'const exports = {}, module = {}\n' + source.trimEnd() + '\n\nexport const Inflate = exports.Inflate\n'
}

function replace(text, before, after) {
    assert(text.includes(before), 'Missing version marker ' + before)
    return text.replace(before, after)
}

function read(name) {
    return lf(fs.readFileSync(path.join(vendor, name), 'utf8'))
}

async function updateNpm(name, pin, notice, check) {
    const next = check ? pin : newest(await (await get(registry + name)).json(), pin)
    const current = await npmSource(name, pin)
    const candidate = next === pin ? current : await npmSource(name, next)
    checkLicenses(notice, current.licenses, candidate.licenses)
    const label = version => name + ' ' + version
    const heading = version => '[' + label(version) + '](https://www.npmjs.com/package/' +
        name + '/v/' + version + ')'
    notice = replace(notice, heading(pin.version), heading(next.version))
    if (name === 'pako') {
        assert(read('pako.mjs') === pako(pin.version, current.source), 'Review the Qt pako wrapper')
        return { next, notice, file: 'pako.mjs', text: pako(next.version, candidate.source) }
    }
    const qt = merge(read('qrc.mjs'), current.source, candidate.source)
    return { next, notice, file: 'qrc.mjs', text: replace(qt, label(pin.version), label(next.version)) }
}

async function updateKugou(sha, notice, check) {
    const head = check ? sha : execFileSync('git',
        ['ls-remote', 'https://github.com/' + repo + '.git', 'HEAD'],
        { encoding: 'utf8', timeout: 30000 }).split(/\s/)[0]
    const old = await kugouSource(sha)
    const latest = head === sha ? old : await kugouSource(head)
    checkLicenses(notice, old.licenses, latest.licenses)
    // Unrelated repository changes (including line shifts) do not require an update.
    const next = old.source === latest.source ? sha : head
    const ref = commit => commit + '/util/util.js' + (commit === sha ? old.lines : latest.lines)
    notice = replace(notice, ref(sha), ref(next))
    return { next, notice, file: 'krc.mjs', text: merge(read('krc.mjs'), old.source, latest.source) }
}

// Keep each source's pin, code and notice together even if another source needs a manual port.
async function collect(pins, notice, resolve) {
    const files = {}
    const errors = []
    for (const name of ['qrc-decoder', 'pako', 'KuGouMusicApi']) {
        const pin = pins[name]
        try {
            const result = await resolve(name, pin, notice)
            if (result.next === pin) continue
            pins[name] = result.next
            files[result.file] = result.text
            notice = result.notice
        } catch (error) {
            errors.push(name + ': ' + error.message.split('\n')[0])
        }
    }
    if (errors.length && !Object.keys(files).length) throw Error(errors.join('\n'))
    return { files: { ...files, 'NOTICE.md': notice }, errors }
}

async function update(check) {
    const pins = JSON.parse(fs.readFileSync(lock, 'utf8'))
    const { files, errors } = await collect(pins, read('NOTICE.md'), (name, pin, notice) =>
        name === 'KuGouMusicApi' ? updateKugou(pin, notice, check) : updateNpm(name, pin, notice, check))
    for (const error of errors) console.warn('::warning::Skipped ' + error)
    if (check) return
    for (const [name, text] of Object.entries(files)) {
        if (text !== read(name)) fs.writeFileSync(path.join(vendor, name), text)
    }
    const json = JSON.stringify(pins, null, 2) + '\n'
    if (json !== lf(fs.readFileSync(lock, 'utf8'))) fs.writeFileSync(lock, json)
}

if (require.main === module) {
    update(process.argv.includes('--check')).catch(error => {
        console.error(error.message)
        process.exitCode = 1
    })
}

module.exports = { newest, unpack, extractKugou, merge, checkLicenses, collect }
