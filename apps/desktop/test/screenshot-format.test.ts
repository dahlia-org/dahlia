import { expect, test } from "bun:test";
import { imageFormat } from "../src/contract/screenshot-format";
import { LibraryFixture, testImage } from "./fixtures/library";

const ascii = (text: string) => Uint8Array.from(text, char => char.charCodeAt(0));

test("screenshot bytes identify their own format", () => {
  expect(imageFormat(testImage("webp"))).toBe("webp");
  expect(imageFormat(testImage("jpeg"))).toBe("jpeg");
  expect(imageFormat(testImage("png"))).toBe("png");
  expect(() => imageFormat(ascii("RIFF\0\0\0\0WAVEfmt "))).toThrow();
  expect(() => imageFormat(ascii("RIFF\0\0\0\0WEB"))).toThrow();
  expect(() => imageFormat(Uint8Array.of(0xff, 0xd8))).toThrow();
  expect(() => imageFormat(new Uint8Array())).toThrow();
});

test("stored screenshots and their crops are served with their own media type", () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const old = store.addShot(id, testImage("jpeg"), 1000);
  const shot = store.addShot(id, testImage("png"), 2000);
  store.editImage(id, shot, 0, {left: 0, top: 0, right: 0.5, bottom: 1}, testImage("webp"), "");
  expect(store.image(id, old)).toStartWith("data:image/jpeg;base64,");
  expect(store.image(id, shot)).toBe(`data:image/webp;base64,${Buffer.from(testImage("webp")).toString("base64")}`);
  expect(store.image(id, shot, true)).toStartWith("data:image/png;base64,");
  expect(store.published.images({meeting: id, limit: 5, offset: 0}).map(image => [image.id, image.mime_type]))
    .toEqual([[shot, "image/webp"], [old, "image/jpeg"]]);
});
