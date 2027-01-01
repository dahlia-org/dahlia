import { expect, test } from "bun:test";
import { parseTranscript } from "../src/platform/media";

const line = {source:"mic" as const, startMs:1000, endMs:1800, text:" はい "};

test("native transcripts interleave the sources and preserve the warning count",()=>{
  const earlier = {...line, source:"system" as const, startMs:200, text:"Hello"};
  expect(parseTranscript({lines:[{...line},earlier],fallbackCount:1})).toEqual({
    lines:[earlier,{...line,text:"はい"}],fallbackCount:1,
  });
});

test("empty or invalid native results never replace the draft",()=>{
  expect(()=>parseTranscript({lines:[],fallbackCount:0})).toThrow("認識できる発話");
  for (const invalid of [{text:" "},{source:"other"},{startMs:-1},{endMs:500},{startMs:1.2},null]) {
    expect(()=>parseTranscript(JSON.parse(JSON.stringify({lines:[line,invalid && {...line,...invalid}],fallbackCount:0})))).toThrow();
  }
  for (const fallbackCount of [-1,0.1,Infinity]) {
    expect(()=>parseTranscript({lines:[line],fallbackCount})).toThrow();
  }
});
