import {expect, test} from "bun:test";
import {readAttendees} from "../src/contract/calendar-attendees";
import {validateDetection} from "../src/contract/recognition";
import {readSummaryDocument} from "../src/contract/summary-document";
import {readCrop} from "../src/storage/image-analysis";
import {decodeLabels} from "../src/storage/meeting-labels";
import {readAudioIdentity} from "../src/storage/retention";

test("audio retention identity requires parent, folder, and string file identities", () => {
  const saved = {parent: "1:2:3", folder: "1:4:5", files: {"mic.caf": "1:6:7:8:9"}};
  expect(readAudioIdentity(JSON.stringify(saved))).toEqual(saved);
  for (const bad of ["null", "[]", '{"parent":"a","folder":"b"}', '{"parent":"a","folder":"b","files":[]}',
    '{"parent":"a","folder":"b","files":{"mic.caf":1}}', '{"parent":1,"folder":"b","files":{}}']) {
    expect(() => readAudioIdentity(bad)).toThrow();
  }
});

test("library JSON decoders reject malformed rows", () => {
  expect(() => readAttendees('[{"name":"x"}]')).toThrow();
  expect(() => validateDetection(JSON.parse('"maybe"'))).toThrow();
  expect(() => readSummaryDocument({})).toThrow();
  expect(() => readCrop('{"x":"0"}')).toThrow();
  expect(() => decodeLabels('"tag"')).toThrow();
  expect(readCrop(null)).toBeNull();
});
