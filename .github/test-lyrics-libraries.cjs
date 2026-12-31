const test = require('node:test')
const assert = require('node:assert/strict')
const { newest, unpack, extractKugou, merge, checkLicenses, collect } = require('./lyrics-libraries/update.cjs')

test('select the highest stable version on the pinned major without downgrading', () => {
    const pin = { version: '2.1.0', integrity: 'old' }
    const metadata = { versions: {
        '2.9.0': {}, '2.10.0': { dist: { integrity: 'new' } },
        '2.11.0': { deprecated: 'withdrawn' }, '2.11.1-rc.1': {}, '3.0.0': {}
    } }
    const next = newest(metadata, pin)
    assert.deepEqual(next, { version: '2.10.0', integrity: 'new' })
    assert.equal(newest(metadata, next), next)
    assert.equal(newest({ versions: { '2.0.0': {} } }, pin), pin)
})

test('reject changed archives before opening them', () => {
    assert.throws(() => unpack(Buffer.from('invalid'), 'pako', { integrity: 'old' }), /integrity mismatch/)
})

test('only track the KuGou function and its source lines', () => {
    const fn = 'const decodeLyrics = (val) => {\n  return val\n};\n'
    const old = extractKugou('before\n' + fn + 'after\n')
    const next = extractKugou(('more\nbefore\n' + fn).replaceAll('\n', '\r\n'))
    assert.equal(old.source, fn)
    assert.equal(next.source, old.source)
    assert.equal(next.lines, '#L3-L5')
    assert.throws(() => extractKugou('renamed'), /boundary/)
    assert.throws(() => extractKugou(fn + fn), /boundary/)
})

test('preserve local Qt edits and refuse overlapping upstream changes', () => {
    const base = 'original\ncommon\nold\n'
    const local = 'qt\ncommon\nold\n'
    assert.equal(merge(local, base, base), local)
    assert.equal(merge(local, base, 'original\ncommon\nnew\n'), 'qt\ncommon\nnew\n')
    assert.throws(() => merge(local, base, 'other\ncommon\nold\n'), /Port the changes/)
})

test('require review when a license changes or a notice is missing', () => {
    const notice = 'Header\n\nMIT\n\nZlib\n'
    checkLicenses(notice, ['MIT', 'Zlib'], ['MIT', 'Zlib'])
    assert.throws(() => checkLicenses(notice, ['MIT'], ['new']), /License text changed/)
    assert.throws(() => checkLicenses(notice, ['missing'], ['missing']), /Missing license/)
})

test('a manual port keeps its old pin and notice while an independent update proceeds', async () => {
    const pins = { 'qrc-decoder': 'old', pako: 'old', KuGouMusicApi: 'old' }
    const { files, errors } = await collect(pins, 'original', (name, pin, notice) => {
        if (name === 'qrc-decoder') throw Error('Qt conflict')
        if (name === 'KuGouMusicApi') return { next: pin }
        return { next: 'new', notice: notice + ' + pako', file: 'pako.mjs', text: 'new code' }
    })
    assert.deepEqual(pins, { 'qrc-decoder': 'old', pako: 'new', KuGouMusicApi: 'old' })
    assert.deepEqual(files, { 'pako.mjs': 'new code', 'NOTICE.md': 'original + pako' })
    assert.deepEqual(errors, ['qrc-decoder: Qt conflict'])
})

test('a failed check cannot be mistaken for a clean run with no updates', async () => {
    await assert.rejects(collect({}, '', async () => { throw Error('offline') }), /pako: offline/)
})
