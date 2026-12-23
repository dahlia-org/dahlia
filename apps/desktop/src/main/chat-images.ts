import { chatImageLimits, type ChatImages } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import type { Media } from "../platform/media";

function decode(data:string, limit:number) {
  if (typeof data!=="string" || !data.length || data.length>Math.ceil(limit/3)*4) throw new Error("画像のサイズを確認してください。");
  const bytes = Buffer.from(data,"base64");
  if (bytes.length>limit || bytes.toString("base64")!==data) throw new Error("画像のデータを確認してください。");
  return bytes;
}

export async function prepareChatImage(media:Pick<Media,"preview">, data:string) {
  const bytes = decode(data,chatImageLimits.inputBytes);
  const signature = bytes.subarray(0,12).toString("hex");
  if (!/^(?:ffd8ff|89504e470d0a1a0a|47494638(?:37|39)61|49492a00|4d4d002a|52494646.{8}57454250)/.test(signature)) {
    throw new Error("PNG・JPEG・GIF・TIFF・WebP の画像を選択してください。");
  }
  return media.preview(bytes,AbortSignal.timeout(10_000));
}

export function chatImageBytes(images:ChatImages, destination:ModelChoice) {
  if (images.provider!==destination.provider || images.model!==destination.model) {
    throw new Error("送信先が変わりました。画像とモデルを確認してください。");
  }
  if (!Array.isArray(images.jpegs) || !images.jpegs.length || images.jpegs.length>chatImageLimits.count) {
    throw new Error("画像は1〜10枚まで添付できます。");
  }
  let remaining = chatImageLimits.totalBytes;
  return images.jpegs.map(data=>{
    const bytes = decode(data,remaining);
    if (bytes.length<5 || bytes.readUIntBE(0,3)!==0xffd8ff || bytes.readUInt16BE(bytes.length-2)!==0xffd9) {
      throw new Error("画像を添付し直してください。");
    }
    remaining -= bytes.length;
    return bytes;
  });
}
