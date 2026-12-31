import { Inflate } from "./vendor/pako.mjs"

// Qt has no TextDecoder. Let pako join split UTF-8 sequences across chunks.
export function inflateText(bytes) {
    const stream = new Inflate({ to: "string" })
    let text = ""
    stream.onData = chunk => {
        if (text.length + chunk.length > 1024 * 1024)
            throw new RangeError("Oversized lyric")
        text += chunk
    }
    if (!stream.push(bytes, true) || !stream.ended || stream.err)
        throw new Error("Incomplete lyric")
    return text.replace(/^\uFEFF/, "")
}
