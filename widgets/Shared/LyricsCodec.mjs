import { decryptQrc } from "./vendor/qrc.mjs"
import { decodeLyrics } from "./vendor/krc.mjs"

export function qrc(value) {
    if (typeof value !== "string" || value.length > 1024 * 1024)
        return ""
    const text = value.trim()
    if (/^[<\[]/.test(text))
        return text
    if (!text || text.length > 256 * 1024 || text.length % 16 || /[^0-9a-f]/i.test(text))
        return ""
    try {
        return decryptQrc(text)
    } catch (error) {
        return ""
    }
}

// Qt.atob returns a UTF-8 string and cannot round-trip compressed bytes.
function base64Bytes(value) {
    const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    const bytes = new Uint8Array(Math.floor(value.replace(/=+$/, "").length * 3 / 4))
    let bits = 0
    let buffer = 0
    let index = 0
    for (const char of value) {
        if (char === "=")
            break
        buffer = buffer << 6 | alphabet.indexOf(char)
        bits += 6
        if (bits >= 8) {
            bits -= 8
            bytes[index++] = buffer >>> bits
        }
    }
    return bytes
}

export function krc(value) {
    if (typeof value !== "string" || !value || value.length > 2 * 1024 * 1024
            || value.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(value))
        return ""
    try {
        // Some downloads carry plain KRC or LRC regardless of contenttype.
        if (value.startsWith("a3JjM")) {
            const bytes = base64Bytes(value)
            if (bytes[3] !== 0x31)
                return ""
            return decodeLyrics(bytes)
        }
        return typeof Qt === "undefined" ? Buffer.from(value, "base64").toString("utf8") : Qt.atob(value)
    } catch (error) {
        return ""
    }
}
