import { expect, test } from "bun:test";
import { setModelsVisible, checkedModelVisibility, modelCatalog, modelID, toggleVisibility, visibleModels } from "../src/contract/model-visibility";
import { chatModel } from "../src/main/chat-model";
import { settingsCatalog } from "../src/main/settings-actions/catalog";
import { prepareSettings } from "../src/main/settings-actions/changes";
import { searchModels } from "../src/ui/model-search";
import { modelDisplayName } from "../src/ui/model-name";
import { LibraryFixture } from "./fixtures/library";

const first = {provider:"first.cloud.databricks.com",model:"top"};
const recommended = {...first,model:"small",defaultVisible:true};
const second = {...first,provider:"second.cloud.databricks.com"};
const text = {provider:"subscription",model:"family/text",defaultVisible:true};
const vision = {...text,model:"family/vision",defaultVisible:false,vision:true};
const models = [first,recommended,second,text,vision];

test("preferred models and gateway fallback are scoped by provider, not model name",()=>{
  expect(visibleModels(models,{}).map(modelID)).toEqual([recommended,second,text].map(modelID));
  expect(visibleModels([vision],{}).map(modelID)).toEqual([modelID(vision)]);
  const show = {[modelID(first)]:true,[modelID(recommended)]:false,[modelID(text)]:false};
  expect(visibleModels(models,show).map(modelID)).toEqual([first,second].map(modelID));
  expect(visibleModels(models.slice(1),show).map(modelID)).toEqual([recommended,second].map(modelID));
  expect(visibleModels(models,show).map(modelID)).toEqual([first,second].map(modelID));
  expect(first).not.toHaveProperty("hidden");
});

test("toggling a rescued gateway keeps its last visible model and leaves other providers untouched",()=>{
  const previous = {[modelID(recommended)]:false,[modelID(text)]:false};
  const catalog = modelCatalog(models,previous);
  expect(toggleVisibility(previous,catalog,catalog[1]!)).toEqual(previous);
  const next = toggleVisibility(previous,catalog,catalog[0]!);
  expect(next).toEqual({[modelID(first)]:true,[modelID(text)]:false});
  expect(visibleModels(models,next).map(modelID)).toEqual([first,recommended,second].map(modelID));
  expect(toggleVisibility(next,modelCatalog(models,next),modelCatalog(models,next)[0]!)).toEqual({[modelID(text)]:false});
});

test("model search normalizes multiple terms, including providers and nested model IDs",()=>{
  expect(searchModels(models,"ＶＩＳＩＯＮ　subscription")).toEqual([vision]);
  expect(searchModels(models,"top second")).toEqual([second]);
  expect(searchModels(models,"family/")).toEqual([text,vision]);
});

test("display names prefer the catalog, format gateway slugs and leave unknown identifiers intact",()=>{
  const model="system.ai.claude-opus-5-5";
  expect(modelDisplayName({model,name:"  Team model  "})).toBe("Team model");
  for (const name of [undefined," ",model,"claude-opus-5-5"]) {
    expect(modelDisplayName({model,name})).toBe("Claude Opus 5.5");
  }
  expect(modelDisplayName({model:"system.ai.gpt-6-1-sol"})).toBe("GPT 6.1 Sol");
  expect(modelDisplayName({model:"system.ai.kimi-k3-1-pro"})).toBe("Kimi K3.1 Pro");
  expect(modelDisplayName({model:"gpt-4o-2024-08-06"})).toBe("GPT 4o 2024 08 06");
  expect(modelDisplayName({model:"system.ai.internal-7-2",name:"internal-7-2"})).toBe("system.ai.internal-7-2");
});

test("search keeps both destinations with the same display name and accepts names, IDs and hosts",()=>{
  const choices=[first,second].map(item=>({...item,model:"system.ai.claude-opus-5-5"}));
  expect(searchModels(choices,"Ｏｐｕｓ　5.5")).toEqual(choices);
  expect(searchModels(choices,"second opus")).toEqual([choices[1]]);
  expect(searchModels(choices,"first system.ai.claude-opus-5-5")).toEqual([choices[0]]);
  const named={...text,name:"要約専用"};
  expect(searchModels([...choices,named],"要約 subscription")).toEqual([named]);
});

test("invalid visibility values and malformed identifiers cannot enter preferences",()=>{
  for (const input of [null,[],false,"",{bad:false},{"/abc":true},{"provider/":true},{"host/abc\n":true},{"host/abc":1}]) {
    expect(()=>checkedModelVisibility(input)).toThrow("表示設定");
  }
  expect(Object.keys(checkedModelVisibility({"z/a":false,"a/b/c":true}))).toEqual(["a/b/c","z/a"]);
});

test("hiding a model prevents new AI choices, even during approval, but preserves existing runs",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const request = {id:"summary.model",value:modelID(text)};
  const proposal = prepareSettings(store,models,[request]);
  store.preferences.save({...store.preferences.read(),...text,modelVisibility:{[modelID(text)]:false}});
  expect(proposal.commit!(models).result.conflicts).toContainEqual(expect.objectContaining({id:request.id}));
  expect(()=>prepareSettings(store,models,[request])).toThrow("Invalid choice");
  expect(()=>prepareSettings(store,models,[{id:"agents.modelVisibility",value:0}])).toThrow("Not editable");
  const settings=store.preferences.read();
  expect(settingsCatalog(settings,models).find(item=>item.id==="agents.modelVisibility")).toMatchObject({page:"providers",value:1});
  expect(settingsCatalog(settings,models).find(item=>item.id===request.id)?.options).not.toContain(modelID(text));
  expect(await chatModel({models:async()=>models},settings)).toMatchObject({provider:text.provider,model:text.model});
});

test("disable all applies to every search hit and keeps one visible gateway model",()=>{
  const items=Array.from({length:45},(_,i)=>({...text,model:"target-"+i}));
  const previous={[modelID(first)]:true,[modelID(vision)]:true};
  const catalog=modelCatalog([...models,...items],previous);
  const filtered=setModelsVisible(previous,catalog,searchModels(catalog,"target"),false);
  expect(visibleModels([...models,...items],filtered).map(modelID)).toEqual(models.map(modelID));
  const all=setModelsVisible(previous,catalog,catalog,false);
  expect(visibleModels([...models,...items],all).map(modelID)).toEqual([first,second].map(modelID));
});

test("enable all restores matching defaults and includes opt-in models without changing other results",()=>{
  const previous={[modelID(text)]:false,[modelID(recommended)]:false};
  const matches=searchModels(modelCatalog(models,previous),"family");
  const next=setModelsVisible(previous,modelCatalog(models,previous),matches,true);
  expect(next).toEqual({[modelID(vision)]:true,[modelID(recommended)]:false});
  expect(visibleModels(models,next).filter(item=>item.provider===text.provider)).toHaveLength(2);
});

test("enabling results preserves a rescued gateway default inside or outside the filter",()=>{
  const previous={[modelID(recommended)]:false};
  const catalog=modelCatalog(models,previous);
  for (const matches of [catalog.slice(0,2),catalog.slice(0,1)]) {
    const next=setModelsVisible(previous,catalog,matches,true);
    expect(visibleModels(models,next).map(modelID)).toEqual([first,recommended,second,text].map(modelID));
  }
});
