// DiskMonitor reports volumes, not physical IDs. CIM supplies topology, capacity and
// Windows health. Never group by model, even while the first CIM query is pending.
function build(topology, nativeDrives, readings) {
    const disks = Array.from(topology?.disks ?? [])
    const volumes = Array.from(topology?.volumes ?? [])
    const byLetter = new Map()
    for (const drive of nativeDrives) {
        byLetter.set(drive.letter, drive)
        if (!volumes.some(v => v.letter === drive.letter)) {
            const number = drive.letter
            disks.push({ number, model: drive.model || drive.name || number + ":", size: drive.total })
            volumes.push({ disk: number, letter: drive.letter })
        }
    }
    const known = n => n != null && n >= 0
    const plain = name => String(name ?? "").toLowerCase().replace(/[^a-z0-9]/g, "")
    function matches(a, b) {
        const x = plain(a), y = plain(b)
        return x && y && (x.includes(y) || y.includes(x))
    }
    function sensors(disk) {
        const exact = readings.find(r => r.number != null && r.number === disk.number)
        if (exact) return exact
        // Older sensor tasks only identify disks by name. Avoid assigning one
        // reading to two identical drives when no physical ID is available.
        const candidates = readings.filter(r => r.number == null && matches(r.name, disk.model))
        if (candidates.length !== 1 || disks.filter(d => matches(candidates[0].name, d.model)).length !== 1)
            return {}
        return candidates[0]
    }
    return disks.map(disk => {
        const s = sensors(disk)
        const parts = volumes.filter(v => v.disk === disk.number).sort((a, b) => a.letter.localeCompare(b.letter))
        const drives = parts.map(v => byLetter.get(v.letter)).filter(Boolean)
        const first = key => drives.map(d => d[key]).find(known)
        const rate = (key, fallback) => drives.length && drives.every(d => known(d[key]))
            ? drives.reduce((sum, d) => sum + d[key], 0) : fallback
        const type = drives[0]?.type || (disk.busType === "NVMe" ? "NVMe" : disk.mediaType)
        const temp = first("temperature") ?? s.temp
        const life = first("health") ?? s.life ?? (s.used != null ? Math.max(0, 100 - s.used) : null)
        const limit = first("temperature_limit")
        const defaults = type === "NVMe" ? [70, 80] : type === "HDD" ? [50, 55] : [60, 70]
        const limits = [s.warnTemp || (limit > 10 ? limit - 10 : defaults[0]), s.critTemp || limit || defaults[1]]
        const reasons = []
        if (disk.health === "Unhealthy")
            reasons.push({ level: 2, text: qsTr("Windows reports it unhealthy") })
        else if (disk.health === "Warning")
            reasons.push({ level: 1, text: qsTr("Windows reports a problem") })
        if (temp != null && temp >= limits[0])
            reasons.push({ level: temp >= limits[1] ? 2 : 1, text: qsTr("%1 °C, hot").arg(Math.round(temp)) })
        if (life != null && life < 20)
            reasons.push({ level: life < 10 ? 2 : 1, text: qsTr("%1% of its life left").arg(Math.round(life)) })
        if (s.spare != null && s.spareThreshold != null && s.spare < s.spareThreshold + 10)
            reasons.push({ level: s.spare <= s.spareThreshold ? 2 : 1, text: qsTr("Spare area %1%").arg(Math.round(s.spare)) })
        const entries = parts.map(v => {
            const d = byLetter.get(v.letter)
            const size = d?.total ?? v.size, free = d?.free ?? v.free
            const used = size > 0 ? (size - free) / size * 100 : 0
            return { letter: v.letter, label: d?.name || v.label || "", size, free, used,
                     level: used >= 95 ? 2 : used >= 90 ? 1 : 0 }
        })
        const total = entries.reduce((sum, v) => sum + v.size, 0)
        return {
            number: disk.number, model: disk.model || drives[0]?.model || "", health: disk.health ?? "",
            size: disk.size, volumes: entries, reasons, temp, life, limits,
            written: first("written") ?? (s.written != null ? s.written * 1e9 : null),
            hours: first("power_on") ?? s.hours,
            readRate: rate("read", s.readRate), writeRate: rate("write", s.writeRate),
            used: total > 0 ? entries.reduce((sum, v) => sum + v.size - v.free, 0) / total * 100 : 0,
            glyph: type === "HDD" ? "hard_drive" : type === "USB" || type === "SD" ? "usb" : "hard_drive_2",
            kind: type === "NVMe" ? qsTr("NVMe SSD") : type === "HDD" ? qsTr("Hard drive")
                : type === "USB" ? qsTr("USB drive") : type === "SD" ? qsTr("SD card")
                : type === "SSD" && disk.busType ? qsTr("%1 SSD").arg(disk.busType) : type || "",
            level: Math.max(0, ...reasons.map(r => r.level), ...entries.map(v => v.level))
        }
    }).sort((a, b) => Number(!a.volumes.length) - Number(!b.volumes.length)
        || (a.volumes[0]?.letter ?? "").localeCompare(b.volumes[0]?.letter ?? "") || a.model.localeCompare(b.model))
}
