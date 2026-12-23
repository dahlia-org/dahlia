import { expect, test } from "bun:test";
import type { ModelOption } from "../src/contract/model-visibility";
import { chatModelChoice, chatModelOptions, modelDisambiguation, modelPageSize, reasoningSteps } from "../src/ui/chat/chat-model-options";

const option:ModelOption = {provider:"primary", model:"opus", name:"Claude Opus 5.5", levels:["max","off","low","low"]};

test("the selected chat model stays on the first page without revealing hidden models or reordering the catalog",()=>{
  const preceding=Array.from({length:modelPageSize},(_,index)=>({...option,model:`model-${index}`}));
  const catalog=[...preceding,option];
  expect(chatModelOptions(catalog,option)).toEqual([option,...preceding]);
  expect(chatModelOptions(catalog,preceding[3])).toEqual(catalog);
  expect(chatModelOptions([...preceding,{...option,hidden:true}],option)).toEqual(preceding);
  expect(catalog.at(-1)).toBe(option);
});

test("the chat effort list offers automatic and only supported levels in increasing order", () => {
  expect(reasoningSteps(option)).toEqual([undefined,"off","low","max"]);
  expect(reasoningSteps({...option,levels:["high"]})).toEqual([undefined,"high"]);
  expect(reasoningSteps({...option,levels:["off"]})).toEqual([]);
  expect(reasoningSteps(undefined)).toEqual([]);
});

test("keeping a model preserves valid effort; changing model or provider resets it", () => {
  const original = {provider:option.provider,model:option.model,thinking:"low"} as const;
  expect(chatModelChoice(option,original)).toEqual(original);
  expect(chatModelChoice({...option,levels:["max"]},original)).toEqual({provider:"primary",model:"opus"});
  expect(chatModelChoice({...option,provider:"secondary"},original)).toEqual({provider:"secondary",model:"opus"});
  expect(chatModelChoice({...option,model:"alternate"},original)).toEqual({provider:"primary",model:"alternate"});
});

test("the list qualifies only ambiguous display names with provider or model IDs", () => {
  const second = {...option,provider:"secondary"};
  const alias = {...option,model:"alternate"};
  expect(modelDisambiguation([option])(option)).toBeUndefined();
  expect(modelDisambiguation([option,second])(option)).toBe("primary");
  expect(modelDisambiguation([option,alias])(alias)).toBe("alternate");
  expect(modelDisambiguation([option,alias,second])(alias)).toBe("primary / alternate");
});
