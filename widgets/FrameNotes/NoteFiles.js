// Only a missing file means a fresh store. FileStore.read also returns "" on failure.
function readList(files, target, legacy, key) {
    const raw = files.read(target)
    if (raw.trim() !== "" || files.exists(target))
        return parseList(raw, target, key)
    if (!legacy || !files.exists(legacy))
        return null

    // Copy once into the theme's data folder. Keep the original as a backup.
    const source = files.read(legacy)
    const list = parseList(source, legacy, key)
    if (files.exists(target) || !files.write(target, source) || files.read(target) !== source)
        throw new Error(qsTr("Could not copy %1 to %2. The original file was kept.").arg(legacy).arg(target))
    return list
}

function parseList(raw, path, key) {
    let list
    try {
        list = JSON.parse(raw)[key]
    } catch (e) {
        // A parser error can include private text from the document.
        throw new Error(qsTr("Could not read %1. Check file access and JSON syntax.").arg(path))
    }
    if (!Array.isArray(list) || !list.every(row => row && typeof row.uid === "string" && typeof row.text === "string"))
        throw new Error(qsTr("%1 does not contain a valid list of %2.").arg(path).arg(key))
    return list
}
