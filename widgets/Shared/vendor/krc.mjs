// KuGouMusicApi decodeLyrics, adapted for Qt. See NOTICE.md.
import { inflateText } from "../LyricsInflate.mjs"

export function decodeLyrics(bytes) {
  const enKey = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];
  const krcBytes = bytes.slice(4); // 跳过前 4 字节文件头
  const len = krcBytes.byteLength;

  // XOR 异或解密
  for (let index = 0; index < len; index += 1) {
    krcBytes[index] = krcBytes[index] ^ enKey[index % enKey.length];
  }
  return inflateText(krcBytes)
}
