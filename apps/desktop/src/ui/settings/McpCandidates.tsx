import { useEffect, useState } from "react";
import { ChevronDown, CirclePause, Globe, Plus, RefreshCw, Terminal } from "lucide-react";
import { mcpSources, type Candidate, type Connection, type ConnectionRequests } from "../../contract/connections";
import type { RequestClient } from "../../contract/request";
import { McpImportDialog, type McpChoice } from "./McpImportDialog";
import { translate as t } from "../language";
import { HarnessIcon } from "../HarnessTabs";
import { useComposerPopover } from "../chat/useComposerPopover";
import { SettingsSection } from "./SettingRow";

const sourceLabel={Codex:"Codex",Claude:"Claude Code",Unity:"Unity Gateway"};

type Source=keyof typeof sourceLabel;

function SourceIcon({source}:{source:Source}) {
  return source==="Unity" ? <i aria-hidden className="ai-logo" data-provider="Databricks"/> : <HarnessIcon name={source}/>;
}

export function ServerInfo({name,endpoint,stdio,sources,disabled}:{
  name:string;endpoint:string;stdio:boolean;sources?:Source[];disabled?:boolean;
}) {
  const label=sources?.map(key=>sourceLabel[key]).join(", ");
  return <>
    <strong>{stdio ? <Terminal aria-hidden/> : <Globe aria-hidden/>}<bdi>{name}</bdi>
      {disabled && <CirclePause aria-label={t("元の設定でオフ")}/>}
    </strong>
    <bdi dir="ltr">{endpoint}</bdi>
    {sources && <small className="mcp-source" aria-label={label}>
      {sources.map(source=><SourceIcon key={source} source={source}/>)}<bdi>{label}</bdi>
    </small>}
  </>;
}

export function mcpChoices(items:Candidate[],servers:Connection[],filter:string,host?:string,catalog:string[]=[]):McpChoice[] {
  const groups=new Map<string,Candidate[]>();
  for (const item of items) {
    const group=groups.get(item.identity);
    if (group) group.push(item);
    else groups.set(item.identity,[item]);
  }
  const choices:McpChoice[]=[];
  for (const group of groups.values()) {
    if (group.some(item=>servers.some(row=>row.source==="Dahlia" && row.copiedFrom===item.source && (row.sourceName ?? row.name)===item.name))) continue;
    const item=filter ? group.find(row=>row.source===filter) : group.find(row=>!row.disabled) ?? group[0];
    if (!item) continue;
    const sources=filter ? [item.source] : group.map(row=>row.source);
    choices.push({name:item.name,endpoint:item.endpoint,item,sources});
  }
  if (host && (!filter || filter==="Unity")) for (const name of catalog) {
    if (!servers.some(row=>row.source==="Unity" && row.host===host && row.name===name))
      choices.push({name,endpoint:host,sources:["Unity"]});
  }
  return choices.sort((a,b)=>a.name.localeCompare(b.name));
}

type Props={
  api:RequestClient<ConnectionRequests>;servers:Connection[];host?:string;saved:(result:ConnectionRequests["connections"]["response"])=>void;
};

export function McpCandidates({api,servers,host,saved}:Props) {
  const [items,setItems]=useState<Candidate[]>([]);
  const [catalog,setCatalog]=useState<string[]>();
  const [filter,setFilter]=useState<Source|"">("");
  const {button,popup,close}=useComposerPopover('button[aria-pressed="true"]',"end","auto");
  const [loading,setLoading]=useState(true);
  const [discovering,setDiscovering]=useState(false);
  const [errors,setErrors]=useState<string[]>([]);
  const [gatewayError,setGatewayError]=useState(false);
  const [selected,setSelected]=useState<McpChoice>();
  async function scan() {
    setLoading(true);
    const results=await Promise.allSettled(mcpSources.map(source=>api.importCandidates({source})));
    setItems(results.flatMap(result=>result.status==="fulfilled" ? result.value : []));
    setErrors(results.flatMap((result,i)=>result.status==="rejected" ? [sourceLabel[mcpSources[i]]] : []));
    setLoading(false);
  }
  async function discover() {
    if (!host || discovering) return;
    setDiscovering(true);
    setGatewayError(false);
    try { setCatalog(await api.discoverMcp({host})); }
    catch { setCatalog(undefined);setGatewayError(true); }
    finally { setDiscovering(false); }
  }
  function select(value:Source|"") {
    setFilter(value);
    if (value==="Unity" && !catalog) void discover();
  }
  useEffect(()=>{void scan();},[api]);
  const choices=mcpChoices(items,servers,filter,host,catalog);
  const options:(Source|"")[]=["",...mcpSources];
  if (host) options.push("Unity");
  const label=(key:Source|"")=>key ? sourceLabel[key] : t("すべての取得元");
  return <>
    <SettingsSection title={<span className="mcp-toolbar">
      {t("追加できる MCP サーバー")}
      <button type="button" className="mcp-refresh" aria-label={t("一覧を更新")}
        disabled={loading || discovering} onClick={()=>{
          if (filter!=="Unity") void scan();
          if (filter==="Unity" || !filter && catalog) void discover();
        }}><RefreshCw aria-hidden/></button>
      <button type="button" className="mcp-filter" {...button} aria-label={t("取得元")+" · "+label(filter)}>
        {filter && <SourceIcon source={filter}/>}{label(filter)}<ChevronDown aria-hidden/>
      </button>
    </span>} description={<>{t("Codex と Claude Code の設定をコピーします。元のファイルは変更・同期しません。")}
      {host && !catalog && !filter && <button type="button" className="mcp-discover" aria-description={host} disabled={discovering}
        onClick={()=>select("Unity")}>{t("Unity Gateway を検索")}</button>}</>}>
      {(gatewayError ? [...errors,sourceLabel.Unity] : errors).map(name=><small key={name} role="alert">{t("{0} の候補を取得できませんでした。",name)}</small>)}
      <div className="mcp-candidates" aria-busy={loading || discovering}>
        {choices.length>0 && <div className="mcp-candidate mcp-columns">
          <small>{t("サーバー")}</small><small>{t("アドレスまたはコマンド")}</small><small>{t("取得元")}</small>
        </div>}
        {(loading || discovering) && <small>{t("読み込み中…")}</small>}
        {!loading && !discovering && !choices.length && <small>{t("候補がありません。")}</small>}
        {choices.map(choice=><div className="mcp-candidate" key={choice.item?.identity ?? choice.name}>
          <ServerInfo {...choice} stdio={choice.item?.type==="stdio"} disabled={choice.item?.disabled}/>
          <button type="button" disabled={choice.item ? loading : discovering}
            aria-label={t("{0} から {1} を追加",choice.sources.map(key=>sourceLabel[key]).join(", "),choice.name)}
            onClick={()=>setSelected(choice)}><Plus aria-hidden/>{t("追加")}</button>
        </div>)}
      </div>
    </SettingsSection>
    <div {...popup} className="ai-menu mcp-menu" aria-label={t("取得元")}>
      {options.map(key=><button type="button" key={key} aria-pressed={key===filter}
        onClick={()=>{close();select(key);}}>{key && <SourceIcon source={key}/>}{label(key)}</button>)}
    </div>
    {selected && <McpImportDialog api={api} choice={selected} saved={saved} close={()=>setSelected(undefined)}/>}
  </>;
}
