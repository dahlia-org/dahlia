import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { nativeHelper } from "../native";
import { Media } from "../src/platform/media";

const directory=await mkdtemp(join(tmpdir(),"dahlia-language-"));
const japanese="こんにちは。今日は来週の会議で使う資料について、皆さんと一緒に確認したいと思います。";
const english="Hello everybody. I would like to discuss the schedule for our next meeting. Can you please send the documents by Friday morning?";
try {
  const media=new Media(nativeHelper);
  const {detectable}=await media.speechLocales();
  assert.ok(detectable.includes("ja-JP") && detectable.includes("en-US"),"Install Japanese and US English Apple Speech data first");
  let start=0;
  const turns=[japanese,english,japanese];
  const starts:number[]=[];
  for (const [index,text] of turns.entries()) {
    starts.push(start*1000);
    const base=join(directory,`mic-${index}`);
    execFileSync("/usr/bin/say",["-v",text===english ? "Samantha" : "Kyoko","-o",base+".caf","--data-format=LEI16@16000",(text+" ").repeat(9)]);
    await writeFile(base+".start",String(start));
    const info=execFileSync("/usr/bin/afinfo",["-x",base+".caf"],{encoding:"utf8"});
    const frames=Number(info.match(/<audio_packets>(\d+)<\/audio_packets>/)?.[1]);
    assert.ok(frames>0);
    start+=frames/16000;
  }
  const lines=await media.transcribe(directory,AbortSignal.timeout(60_000),"ja-JP",1,["ja-JP","en-US"]);
  for(const [index,pattern] of [/来週/,/schedule.*Friday/i,/来週/].entries()) {
    const segment=lines.filter(line=>line.startMs!>=starts[index]! && line.endMs!<=(starts[index+1] ?? start*1000));
    assert.match(segment.map(line=>line.text).join(" "),pattern);
  }
  assert.ok(lines.every((line,i)=>line.source==="mic" && line.endMs!>line.startMs! && (!i || line.startMs!>=lines[i-1]!.endMs!)));
  console.log("PASS: Japanese, English and Japanese in continuous audio",start,"seconds");
} finally {
  await rm(directory,{recursive:true,force:true});
}
