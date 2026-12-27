// Exercise the production QML helper with deterministic disk layouts, including
// SMART fields that hosted Windows VMs cannot expose.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { runInNewContext } = require('node:vm')
const source = readFileSync(__dirname + '/../widgets/FrameDashboard/DiskMetrics.js', 'utf8')
const build = runInNewContext(source + '\nbuild', { qsTr: s => ({ arg: n => s.replace('%1', n) }) })
const topology = {
    disks: [0, 1, 2].map(number => ({
        number, model: 'Twin', size: 1000, busType: 'NVMe', health: ['Healthy', 'Warning', 'Unhealthy'][number]
    })),
    volumes: ['C', 'D', 'E'].map((letter, i) => ({ letter, disk: i === 2 ? 1 : 0, size: 100, free: 20 }))
}
const native = ['C', 'D', 'E'].map((letter, i) => ({
    letter, model: 'Twin', type: 'NVMe', total: 200, free: i ? 50 : 9, read: 5, write: 10,
    temperature: i ? -1 : 52, health: i ? -1 : 0, written: i ? -1 : 12345, power_on: i ? -1 : 0
}))
const sensors = [
    { number: 0, name: 'Twin', life: 30, temp: 23, written: 20, hours: 100, readRate: 400 },
    { number: 1, name: 'Twin', temp: 72, used: 15, warnTemp: 65, critTemp: 75,
      spare: 9, spareThreshold: 10, written: 10, hours: 12 },
    { number: 2, name: 'Twin', life: 65, readRate: 7, writeRate: 8 }
]
const [a, b, c] = build(topology, native, sensors)
assert.deepEqual([a.number, a.volumes.length, a.size, a.temp, a.life, a.written, a.hours, a.readRate, a.writeRate],
                 [0, 2, 1000, 52, 0, 12345, 0, 10, 20])
assert.equal(a.volumes[0].level, 2)
assert.deepEqual([b.number, b.volumes.length, b.temp, b.life, b.written, b.hours], [1, 1, 72, 85, 1e10, 12])
assert.equal(b.reasons.map(r => r.level).join(','), '1,1,2')
assert.deepEqual([c.number, c.volumes.length, c.level, c.life, c.readRate, c.writeRate], [2, 0, 2, 65, 7, 8])
assert.equal(build(null, native, []).length, 3)
assert.equal(build(topology, [], [{ name: 'Twin', temp: 85 }])[1].temp, undefined)
assert.equal(build(topology, [], sensors)[0].volumes[0].used, 80)
assert.equal(build({ disks: [topology.disks[0]] }, [], [{ name: 'Twin', life: 55 }])[0].life, 55)
console.log('PASS: physical disks, duplicate models, unlettered disks, native priority, SMART fallbacks and alerts')
