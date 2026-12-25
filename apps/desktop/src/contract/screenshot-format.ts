const header = (text: string) => Array.from(text, char => char === "?" ? undefined : char.charCodeAt(0));

export const screenshotFormats = {
  webp: {mime: "image/webp", extension: "webp", lossy: true, header: header("RIFF????WEBP")},
  jpeg: {mime: "image/jpeg", extension: "jpg", lossy: true, header: [0xff, 0xd8, 0xff]},
  png: {mime: "image/png", extension: "png", lossy: false, header: header("\x89PNG\r\n\x1a\n")},
} as const;
export type ScreenshotFormat = keyof typeof screenshotFormats;
export const screenshotFormatNames = Object.keys(screenshotFormats) as ScreenshotFormat[];
export const screenshotQualities = [50, 60, 70, 80, 90, 100];
export type ImageEncoding = {format: ScreenshotFormat; quality: number};

export function imageFormat(bytes: Uint8Array): ScreenshotFormat {
  const format = screenshotFormatNames.find(name =>
    screenshotFormats[name].header.every((byte, index) => byte === undefined || bytes[index] === byte));
  if (!format) throw new Error("画像の形式を判別できません。");
  return format;
}
