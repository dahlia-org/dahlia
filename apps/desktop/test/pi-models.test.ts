import { expect, test } from "bun:test";
import { modelKeyService } from "../src/platform/pi-secrets";
import { connectedCatalog } from "../src/platform/pi-models";
import { readReply } from "../src/platform/pi";
import { modelError } from "../src/platform/pi-failures";
import { modelName } from "../src/ui/reasoning";
import { requestError, setLanguage } from "../src/ui/language-core";

test("model keys use the same profile services as the native account list",()=>{
  expect(modelKeyService()).toBe("local.dahlia.electrobun.pi");
  expect(modelKeyService("0123456789abcdef")).toBe("local.dahlia.electrobun.pi.dev.0123456789abcdef");
  expect(modelKeyService("fedcba9876543210")).not.toBe(modelKeyService("0123456789abcdef"));
});

const workspace="fixture.cloud.databricks.com";
const models=[workspace,"anthropic","openai-codex","amazon-bedrock","openai"].map(provider=>({provider,model:"system.ai.example"}));
const catalog={models,accounts:[workspace,"openai-codex"],keyProviders:["amazon-bedrock","openai","anthropic"]};

test("only connected subscriptions, workspaces and registered key providers offer models",()=>{
  const connected=connectedCatalog(catalog,["openai","removed"]);
  expect(connected.models).toEqual([models[0],models[2],models[4]]);
  expect(connected.keyProviders).toEqual([{provider:"amazon-bedrock",saved:false},{provider:"openai",saved:true},{provider:"anthropic",saved:false}]);
  expect(connectedCatalog({...catalog,accounts:["anthropic"]},["anthropic"]).models).toEqual([models[1]]);
  expect(connectedCatalog({...catalog,accounts:[]},[]).models).toEqual([]);
  expect(connectedCatalog({...catalog,accounts:[],keyProviders:[workspace,"openai-codex"]},[workspace,"openai-codex"]).models).toEqual([]);
  expect(connectedCatalog(catalog,undefined)).toEqual({models:[models[0],models[2]],keyProviders:undefined});
  expect(()=>connectedCatalog({models},[])).toThrow("モデル一覧");
  expect(()=>connectedCatalog({...catalog,models:[{...models[0],name:123}]},[])).toThrow("モデル一覧");
});

test("streaming accepts only terminal known, bounded failure codes and translates them",async()=>{
  const failed=(result:unknown)=>new Response(JSON.stringify({result})+"\n").body!;
  const failure={modelFailure:"forbidden"} as const;
  expect(await readReply(failed(failure),()=>{})).toEqual(failure);
  for (const invalid of [{...failure,detail:"private"},{modelFailure:"unknown"},{modelFailure:"toString"}]) {
    await expect(readReply(failed(invalid),()=>{})).rejects.toThrow("応答");
  }
  const stream=new Response('{"result":{"modelFailure":"signIn"}}\n{"delta":"text"}\n').body!;
  await expect(readReply(stream,()=>{})).rejects.toThrow("順序");
  try {
    setLanguage("en");
    expect(requestError(modelError(failure))).toContain("permission");
    expect(modelName(models[0])).toBe(`Pi / ${workspace} / system.ai.example`);
    expect(modelName(models[1])).toBe("anthropic / system.ai.example");
  } finally { setLanguage("ja"); }
});
