import { createSignal, createEffect, createMemo, Show, untrack } from "solid-js";
import { ChevronDown, CirclePause, Globe, Plus, RefreshCw, Terminal } from "@lucide/solid";
import { mcpSources, type Candidate, type Connection, type ConnectionRequests } from "../../contract/connections";
import type { RequestClient } from "../../contract/request";
import { McpImportDialog } from "./McpImportDialog";
import { createTranslator } from "../language";
import { mcpChoices, type McpChoice } from "./mcp-choices";
import { Popover } from "../../../lib/components/ui/popover";
import { SettingsSection } from "./SettingRow";

const sourceLabel={Codex:"Codex",Claude:"Claude Code",Unity:"Unity Gateway"};

type Source=keyof typeof sourceLabel;

function SourceIcon(props:{source:Source}) {
  return props.source==="Unity" ? <i aria-hidden="true" class="ai-logo" data-provider="Databricks"/> : <i aria-hidden="true" class="harness-icon" data-name={props.source}/>;
}

export function ServerInfo(props:{
  name:string;endpoint:string;stdio:boolean;sources?:Source[];disabled?:boolean;
}) {
  const t=createTranslator();
  const label=()=>props.sources?.map(key=>sourceLabel[key]).join(", ");
  return <>
    <strong>{props.stdio ? <Terminal aria-hidden="true"/> : <Globe aria-hidden="true"/>}<bdi>{props.name}</bdi>
      {props.disabled && <CirclePause aria-label={t("元の設定でオフ")}/>}
    </strong>
    <bdi dir="ltr">{props.endpoint}</bdi>
    {props.sources && <small class="mcp-source" aria-label={label()}>
      {props.sources.map(source=><SourceIcon source={source}/>)}<bdi>{label()}</bdi>
    </small>}
  </>;
}

type Props={
  api:RequestClient<ConnectionRequests>;servers:Connection[];host?:string;saved:(result:ConnectionRequests["connections"]["response"])=>void;
};

export function McpCandidates(props:Props) {
  const {api,host,saved}=untrack(()=>({...props}));
  const t=createTranslator();
  const [items,setItems]=createSignal<Candidate[]>([]);
  const [catalog,setCatalog]=createSignal<string[]>();
  const [filter,setFilter]=createSignal<Source|"">("");
  const [loading,setLoading]=createSignal(true);
  const [discovering,setDiscovering]=createSignal(false);
  const [errors,setErrors]=createSignal<string[]>([]);
  const [gatewayError,setGatewayError]=createSignal(false);
  const [selected,setSelected]=createSignal<McpChoice>();
  async function scan() {
    setLoading(true);
    const results=await Promise.allSettled(mcpSources.map(source=>api.importCandidates({source})));
    setItems(results.flatMap(result=>result.status==="fulfilled" ? result.value : []));
    setErrors(results.flatMap((result,i)=>result.status==="rejected" ? [sourceLabel[mcpSources[i]]] : []));
    setLoading(false);
  }
  async function discover() {
    if (!host || discovering()) return;
    setDiscovering(true);
    setGatewayError(false);
    try { setCatalog(await api.discoverMcp({host})); }
    catch { setCatalog(undefined);setGatewayError(true); }
    finally { setDiscovering(false); }
  }
  function select(value:Source|"") {
    setFilter(value);
    if (value==="Unity" && !catalog()) void discover();
  }
  createEffect(()=>true,()=>{void scan();});
  const choices=createMemo(()=>mcpChoices(items(),props.servers,filter(),host,catalog()));
  const options:(Source|"")[]=["",...mcpSources];
  if (host) options.push("Unity");
  const label=(key:Source|"")=>key ? sourceLabel[key] : t("すべての取得元");
  return <>
    <SettingsSection title={<span class="mcp-toolbar">
      {t("追加できる MCP サーバー")}
      <button type="button" class="mcp-refresh" aria-label={t("一覧を更新")}
        disabled={loading() || discovering()} onClick={()=>{
          if (filter()!=="Unity") void scan();
          if (filter()==="Unity" || !filter() && catalog()) void discover();
        }}><RefreshCw aria-hidden="true"/></button>
      <Popover triggerClass="mcp-filter" class="ai-menu mcp-menu" align="end" initial='button[aria-pressed="true"]'
        label={t("取得元")+" · "+label(filter())}
        trigger={<><Show when={filter() || undefined} keyed>{key=><SourceIcon source={key}/>}</Show>{label(filter())}<ChevronDown aria-hidden="true"/></>}>
        {close=>options.map(key=><button type="button" aria-pressed={key===filter() ? "true" : "false"}
          onClick={()=>{close();select(key);}}>{key && <SourceIcon source={key}/>}{label(key)}</button>)}
      </Popover>
    </span>} description={<>{t("Codex と Claude Code の設定をコピーします。元のファイルは変更・同期しません。")}
      {host && !catalog() && !filter() && <button type="button" class="mcp-discover" aria-description={host} disabled={discovering()}
        onClick={()=>select("Unity")}>{t("Unity Gateway を検索")}</button>}</>}>
      {(gatewayError() ? [...errors(),sourceLabel.Unity] : errors()).map(name=><small role="alert">{t("{0} の候補を取得できませんでした。",name)}</small>)}
      <div class="mcp-candidates" aria-busy={loading() || discovering() ? "true" : "false"}>
        {choices().length>0 && <div class="mcp-candidate mcp-columns">
          <small>{t("サーバー")}</small><small>{t("アドレスまたはコマンド")}</small><small>{t("取得元")}</small>
        </div>}
        {(loading() || discovering()) && <small>{t("読み込み中…")}</small>}
        {!loading() && !discovering() && !choices().length && <small>{t("候補がありません。")}</small>}
        {choices().map(choice=><div class="mcp-candidate">
          <ServerInfo {...choice} stdio={choice.item?.type==="stdio"} disabled={choice.item?.disabled}/>
          <button type="button" disabled={choice.item ? loading() : discovering()}
            aria-label={t("{0} から {1} を追加",choice.sources.map(key=>sourceLabel[key]).join(", "),choice.name)}
            onClick={()=>setSelected(choice)}><Plus aria-hidden="true"/>{t("追加")}</button>
        </div>)}
      </div>
    </SettingsSection>
    <Show when={selected()} keyed>{choice=><McpImportDialog api={api} choice={choice} saved={saved} close={()=>setSelected(undefined)}/>}</Show>
  </>;
}
