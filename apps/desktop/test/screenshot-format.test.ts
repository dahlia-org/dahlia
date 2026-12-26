import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { imageFormat } from "../src/contract/screenshot-format";
import { PublishedMedia } from "../src/storage/published-media";
import { SearchIndex } from "../src/storage/search-index";
import { databaseName } from "../src/storage/store";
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

test("screenshot metadata reads image bytes only for the returned page", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  for (let created = 0; created < 40; created++) {
    const shot = store.addShot(id, testImage("png"), created);
    store.editImage(id, shot, 0, null, null, "朝会");
  }
  const workspace = store.workspace;
  store.close();
  using database = new Database(join(fixture.root, databaseName));
  let reads = 0;
  database.function("count_image", (image: Uint8Array) => { reads++; return image; });
  database.exec(`CREATE TEMP VIEW screenshots AS SELECT rowid,id,meeting,created,
    count_image(jpeg) jpeg,recording,offset_ms FROM main.screenshots`);
  const media = new PublishedMedia(database, workspace, new SearchIndex(database, () => false));
  const filter = {meeting: id, limit: 2, offset: 3};
  expect(media.images(filter).map(image => image.created)).toEqual([36, 35]);
  expect(reads).toBe(2);
  reads = 0;
  expect(await media.searchImages(filter, "朝会", new AbortController().signal)).toHaveLength(2);
  expect(reads).toBe(2);
  reads = 0;
  await expect(media.searchImages(filter, "朝会", AbortSignal.abort())).rejects.toThrow();
  expect(reads).toBe(0);
});

test("image search keeps capture order across equal timestamps and rechecks visibility by id", async () => {
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const shots = Array.from({length: 36}, () => {
    const shot = store.addShot(id, testImage("jpeg"), 3000);
    store.documents.annotate({id,shot,caption:"対象",hidden:false});
    return shot;
  });
  const filter = {limit: 5, offset: 31};
  const result = await store.published.searchImages(filter,"対象",new AbortController().signal);
  expect(result.map(row=>row.id)).toEqual(shots.slice(0,5).reverse());
  const shot = shots[0]!;
  const byId = {shot,limit:1,offset:0};
  expect(store.published.images({...byId,meeting:other})).toEqual([]);
  store.documents.annotate({id,shot,caption:"対象",hidden:true});
  expect(store.published.images(byId)).toEqual([]);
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
