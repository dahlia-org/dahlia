import { expect, test } from "bun:test";
import { modelCatalog, type ModelOption } from "../src/contract/model-visibility";
import { chatModelChoice, chatModelOptions, modelAccounts, modelAccountLabel, modelPageSize, reasoningSteps } from "../src/ui/chat/chat-model-options";
import { modelDisplayName } from "../src/ui/model-name";
import { destinationLabel, modelDetail, resolveDestination } from "../src/ui/reasoning";
import { favoriteModels } from "../src/ui/model-stars";
import { searchModels } from "../src/ui/model-search";

const option:ModelOption = {provider:"primary", model:"opus", name:"Claude Opus 5.5", levels:["max","off","low","low"]};

test("account tabs separate managed workspaces and Pi credentials without an all-models tab",()=>{
  const workspace="demo.cloud.databricks.com";
  const first={provider:"Pi",model:"unity-first",workspace,service:"system.ai.gpt-test"};
  const second={...first,workspace:"other.cloud.databricks.com",model:"unity-second"};
  const tabs=[...modelAccounts([first,second,{provider:workspace,model:first.service},
    {provider:"anthropic",model:"opus"},{provider:"openai-codex",model:"gpt"},{...option,hidden:true}]).values()];
  expect(tabs.map(tab=>tab.label)).toEqual(["Databricks","Databricks","Pi Gateway","Claude","ChatGPT"]);
  expect(tabs[0].models).toEqual([first]);
  expect(tabs[1].models).toEqual([second]);
});

test("stars promote visible models before pagination without changing selection or catalog order",()=>{
  const models=Array.from({length:45},(_,i)=>({...option,model:`m${i}`}));
  const favorites=new Set(["primary/m43","primary/m2","missing/model"]);
  const ordered=favoriteModels(models,favorites,false);
  expect(ordered.count).toBe(2);
  expect(ordered.models.slice(0,3)).toEqual([models[2],models[43],models[0]]);
  const page=chatModelOptions(ordered.models,models[39],ordered.count).slice(0,modelPageSize);
  expect(page).toContain(models[39]);
  expect(page[0]).toBe(models[2]);
  expect(favoriteModels(models,favorites,true).models).toEqual([models[2],models[43]]);
  expect(favoriteModels(models,favorites,true,models[39]).models).toEqual([models[39],models[2],models[43]]);
  expect(favoriteModels(models,favorites,true,models[43]).models).toEqual([models[2],models[43]]);
  expect(favoriteModels(models,new Set(),true,models[39]).models).toEqual([models[39]]);
  expect(favorites.has("primary/m39")).toBe(false);
  expect(models[0].model).toBe("m0");
  expect(favoriteModels(models,new Set(),false).models).toEqual(models);
});

test("send disclosures resolve hidden Unity choices by identity or withhold confirmation",()=>{
  const choice={provider:"Pi",model:`unity-${crypto.randomUUID()}`,thinking:"high"} as const;
  const hidden={...choice,workspace:"demo.cloud.databricks.com",service:"system.ai.gpt-test",hidden:true};
  const other={...hidden,model:"unity-other",workspace:"demo.gcp.databricks.com"};
  expect(destinationLabel(choice,[other,hidden])).toContain(`Dahlia / ${hidden.workspace} / ${hidden.service}`);
  for (const catalog of [undefined,[],[other],[{...hidden,service:""}],[{...hidden,workspace:""}]]) {
    expect(resolveDestination(choice,catalog)).toBeUndefined();
    expect(destinationLabel(choice,catalog)).not.toContain(choice.model);
  }
});

test("Unity choices keep short display names and search by workspace without showing internal route IDs",()=>{
  const first={provider:"Pi",model:"unity-first",name:"claude-opus-4-5",service:"system.ai.claude-opus-4-5",workspace:"first.cloud.databricks.com"};
  const second={...first,model:"unity-second",workspace:"second.azuredatabricks.net"};
  expect(modelDisplayName(first)).toBe("Claude Opus 4.5");
  expect(modelDisplayName({...first,name:"Opus"})).toBe("Opus");
  expect(modelAccountLabel(first,modelAccounts([first]))).toBe("first");
  expect(modelAccountLabel(second,modelAccounts([first,second]))).toBe("second");
  const samePrefix={...second,workspace:"first.gcp.databricks.com"};
  const accounts=modelAccounts([first,samePrefix]);
  expect(modelAccountLabel(first,accounts)).toContain(first.workspace);
  expect(modelAccountLabel(samePrefix,accounts)).toContain(samePrefix.workspace);
  const legacy={provider:first.workspace,model:first.service,name:first.name};
  const gateway={...legacy,provider:samePrefix.workspace};
  const mixed=modelAccounts([first,gateway]);
  expect([...mixed.values()].map(account=>account.short)).toEqual([
    `Databricks · ${first.workspace}`,`Pi Gateway · ${gateway.provider}`,
  ]);
  expect(modelAccounts([first,{...gateway,hidden:true}]).values().next().value?.short).toBe("first");
  const owners=modelAccounts([first,legacy]);
  expect(modelAccountLabel(first,owners)).toBe(`Databricks · ${first.workspace}`);
  expect(modelAccountLabel(legacy,owners)).toBe(`Pi Gateway · ${first.workspace}`);
  expect(modelDetail(first,modelDisplayName(first))).toBe(`first/${first.service}`);
  expect(modelDetail(legacy,modelDisplayName(legacy))).toBe(`Pi / ${first.workspace} / ${first.service}`);
  expect(searchModels([first,second],"second system.ai.claude-opus")).toEqual([second]);
});

test("short workspace names apply to picker, search and model details while disclosures retain the host",()=>{
  for (const suffix of ["cloud.databricks.com","azuredatabricks.net","gcp.databricks.com"]) {
    const workspace="dbc-a5d4177a-49dc."+suffix;
    const item={provider:"Pi",model:"unity-id",workspace,service:"system.ai.claude-opus-5"};
    expect(modelDetail(item,"Opus")).toBe("dbc-a5d4177a-49dc/system.ai.claude-opus-5");
    const [named]=modelCatalog([item],{},{[workspace]:"開発"});
    expect(modelAccountLabel(named,modelAccounts([named]))).toBe("開発");
    expect(modelDetail(named,"Opus")).toBe("開発/system.ai.claude-opus-5");
    expect(searchModels([named],"開発")).toEqual([named]);
    expect(searchModels([named],workspace)).toEqual([named]);
    expect(destinationLabel(item,[named])).toContain(workspace);
  }
});

test("the selected chat model stays on the first page without revealing hidden models or reordering the catalog",()=>{
  const preceding=Array.from({length:modelPageSize},(_,index)=>({...option,model:`model-${index}`}));
  const catalog=[...preceding,option];
  expect(chatModelOptions(catalog,option)).toEqual([option,...preceding]);
  expect(chatModelOptions(catalog,preceding[3])).toEqual(catalog);
  expect(chatModelOptions([...preceding,{...option,hidden:true}],option)).toEqual(preceding);
  expect(catalog.at(-1)).toBe(option);
});

test("the chat effort slider offers automatic and only supported levels in increasing order", () => {
  expect(reasoningSteps(option)).toEqual([undefined,"off","low","max"]);
  expect(reasoningSteps({...option,levels:["max","low","high"]})).toEqual([undefined,"low","high","max"]);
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

test("the header distinguishes repeated model names within one account", () => {
  const second = {...option,provider:"secondary"};
  const alias = {...option,model:"alternate"};
  expect(modelAccountLabel(option,modelAccounts([option,second]))).toBe("primary");
  expect(modelAccountLabel(alias,modelAccounts([option,alias,second]))).toBe("primary · alternate");
});

test("duplicate workspace labels include the host even for hidden settings rows",()=>{
  const first={...option,workspace:"team.cloud.databricks.com",service:"system.ai.opus"};
  const other={...first,model:"second",workspace:"prod.azuredatabricks.net"};
  const sibling={...first,model:"sibling"};
  expect(modelCatalog([first,sibling],{})[0].workspaceName).toBe("team");
  const names={[other.workspace]:"team"};
  const catalog=modelCatalog([first,sibling,other],{},names);
  const settings=modelCatalog(catalog,{"primary/second":false});
  expect(settings[2].hidden).toBe(true);
  for (const item of settings) {
    expect(modelDetail(item,"Opus")).toBe(`team (${item.workspace})/system.ai.opus`);
    expect(modelAccountLabel(item,modelAccounts(catalog))).toContain(item.workspace!);
  }
});

test("workspace collisions follow displayed whitespace and Unicode across settings and favorites",()=>{
  const first={...option,workspace:"first.cloud.databricks.com",service:"system.ai.opus",workspaceName:"Team A"};
  for (const workspaceName of ["Team  A","Team　Ａ","team a"]) {
    const other={...first,model:"other",workspace:"second.azuredatabricks.net",workspaceName};
    const models=[first,other];
    const accounts=modelAccounts(models);
    const catalog=modelCatalog(models,{});
    for (const item of catalog) {
      expect(modelDetail(item,"Opus")).toContain(item.workspace!);
      expect(modelAccountLabel(item,accounts)).toContain(item.workspace!);
    }
    expect(other.workspaceName).toBe(workspaceName);
    expect(modelCatalog(catalog,{})).toEqual(catalog);
  }
});
