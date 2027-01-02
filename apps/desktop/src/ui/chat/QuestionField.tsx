import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { ChevronRight, CornerDownLeft, SquareSlash } from "@lucide/solid";
import type { SkillEntry } from "../../contract/agents";
import type { PluginCommand } from "../../contract/chat-plugins";
import type { ChatClient } from "../../contract/chat-window";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { skillChoices } from "../skill-choices";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { matchingCommands, pluginDraft, positionCommands, type Item } from "./commands";
import "./plugin-commands.css";

type CommandAPI=Pick<ChatClient,"mySkills"|"pluginCommands"|"pluginText">;
type Props={
  api:CommandAPI;commands:ReturnType<typeof createCommands>;
  prompt:string;meeting:boolean;disabled:boolean;canCompact:boolean;input:(input:HTMLTextAreaElement)=>void;
  reset:()=>void;compose:(active:boolean)=>void;edit:(value:string)=>void;command:(name:string)=>void;send:(reverse:boolean)=>void;
};

function PluginInsertion(props:{api:Props["api"];command:PluginCommand;prompt:string;disabled:boolean;close:()=>void;insert:(text:string)=>void}) {
  let dialog!:HTMLDialogElement;
  const t=createTranslator();
  const [body,display]=createSignal("");
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const command=untrack(()=>props.command);
  const read=()=>props.api.pluginText({id:command.id});
  createEffect(()=>true,()=>{
    dialog.showModal();
    void read().then(text=>{if (dialog.open) display(text);},reason=>{if (dialog.open) fail(requestError(reason));});
    return ()=>dialog.close();
  });
  async function insert() {
    if (!body() || busy() || props.disabled || error()) return;
    lock(true);
    try {
      const current=await read();
      if (!dialog.open || props.disabled) return;
      if (current!==body()) throw Error(t("プラグインの確認をやり直してください。"));
      props.insert(pluginDraft(command,current,props.prompt));
    } catch (reason) {if (dialog.open) fail(requestError(reason));}
    finally {if (dialog.open) lock(false);}
  }
  return <dialog class="plugin-insertion settings" ref={dialog} aria-labelledby="plugin-command" onCancel={props.close}>
    <div><small>{command.plugin} · {t(command.kind==="skill" ? "スキル" : "プロンプト")}</small><h2 id="plugin-command"><bdi>{command.name}</bdi></h2></div>
    <Show when={body()} fallback={!error() && <small role="status">{t("読み込み中…")}</small>}><pre dir="auto">{body()}</pre></Show>
    <p>{t("下書きの先頭に追加します。送信前に編集できます。")}</p>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <div class="actions">
      <button type="button" onClick={props.close}>{t("キャンセル")}</button>
      <button type="button" class="primary" disabled={!body() || !!error() || props.disabled || busy()} onClick={insert}>{t("下書きに追加")}</button>
    </div>
  </dialog>;
}

export function createCommands(api:CommandAPI,changes:EventTarget,fail:(message:string)=>void) {
  const [entries,setEntries]=createSignal<SkillEntry[]>([]);
  const skills=createMemo(()=>skillChoices(entries()));
  const [plugins,setPlugins]=createSignal<PluginCommand[]>([]);
  const [plugin,preview]=createSignal<{command:PluginCommand;viaSlash:boolean}>();
  const [menu,openMenu]=createSignal(false);
  const [active,suggest]=createSignal(false);
  createEffect(()=>menu() || active(),enabled=>{
    if (!enabled) return;
    const local=latestRequest(),extensions=latestRequest();
    const refresh=()=>local.run(()=>api.mySkills({}),setEntries,reason=>{
      setEntries([]);fail(requestError(reason));
    });
    const reload=()=>extensions.run(()=>api.pluginCommands({}),setPlugins,reason=>{
      setPlugins([]);fail(requestError(reason));
    });
    void refresh();void reload();
    const stop=observeWorkspace(changes,change=>{
      if (change.kind==="skills") void refresh();
      if (change.kind==="plugins") void reload();
    });
    return ()=>{stop();local.cancel();extensions.cancel();setPlugins([]);setEntries([]);};
  });
  return {skills,plugins,plugin,preview,openMenu,suggest};
}

export function CommandMenu(props:Pick<Props,"commands"|"disabled"|"command"|"canCompact"> & {close:()=>void}) {
  const t=createTranslator();
  const {skills,plugins,preview}=props.commands;
  return <label class="composer-commands"><SquareSlash/>{t("コマンド")}<ChevronRight/>
    <select aria-label={t("スキルを呼び出す")} disabled={props.disabled} onChange={event=>{
      const name=event.currentTarget.value;
      event.currentTarget.value="";
      props.close();
      if (name.startsWith("/")) props.command(name);
      else {
        const item=plugins().find(item=>item.id===name);
        if (item) preview({command:item,viaSlash:false});
      }
    }}>
      <option value="" selected disabled>{t("スキルを呼び出す…")}</option>
      <option value="/clear">/clear · {t("新しいセッション")}</option>
      <Show when={props.canCompact}><option value="/compact">/compact · {t("会話を圧縮")}</option></Show>
      <option value="/learn">{t("/learn · 手順を提案")}</option>
      <For each={skills()}>{skill=><option value={"/skill:"+skill.name}>{skill.label}</option>}</For>
      <Show when={plugins().length}><optgroup label={t("プラグイン")}>
        <For each={plugins()}>{item=><option value={item.id}>{item.name} · {item.plugin} · {t(item.kind==="skill" ? "スキル" : "プロンプト")}</option>}</For>
      </optgroup></Show>
    </select>
  </label>;
}

export function QuestionField(props:Props) {
  const t=createTranslator();
  const id=crypto.randomUUID();
  let field!:HTMLTextAreaElement,list!:HTMLDivElement;
  // WebKit owns the marked text until composition ends, even when history refreshes.
  createEffect(()=>props.prompt,prompt=>{
    if (!field.dataset.composing && field.value!==prompt) field.value=prompt;
  });
  const [visible,show]=createSignal(false);
  const [active,highlight]=createSignal(0);
  const {skills,plugins,plugin,preview,suggest}=props.commands;
  const suggesting=createMemo(()=>visible() && !props.disabled && !plugin() && /^\/[^\s]*$/.test(props.prompt));
  createEffect(suggesting,enabled=>{suggest(enabled);});
  const items=createMemo(()=>suggesting() ? matchingCommands(props.prompt,skills(),props.canCompact,plugins()) : []);
  const index=()=>Math.min(active(),items().length-1);
  createEffect(()=>items().length>0,open=>open ? positionCommands(list,field) : undefined);
  createEffect(()=>[index(),items().length] as const,([offset,count])=>{
    if (count) list.children[offset]?.scrollIntoView({block:"nearest"});
  });
  function choose(item:Item) {
    show(false);
    if (item.plugin) preview({command:item.plugin,viaSlash:true});
    else props.command(item.name);
  }
  function update() {
    props.edit(field.value);
    highlight(0);show(true);
  }
  function endComposition() {
    delete field.dataset.composing;
    props.compose(false);
  }
  function keyDown(event:KeyboardEvent) {
    if (event.defaultPrevented || field.dataset.composing || event.isComposing || event.keyCode===229 || event.shiftKey || event.ctrlKey || event.altKey) return;
    const choices=items();
    if (event.key==="Enter" && (event.metaKey || !choices.length)) {
      show(false);
      if (!event.repeat) props.send(event.metaKey);
    } else {
      if (event.metaKey || !choices.length) return;
      switch (event.key) {
        case "ArrowDown": highlight((index()+1)%choices.length); break;
        case "ArrowUp": highlight((index()+choices.length-1)%choices.length); break;
        case "Tab": case "Enter": choose(choices[index()]); break;
        case "Escape": show(false); break;
        default:return;
      }
    }
    event.preventDefault();
    event.stopPropagation();
  }
  return <>
    <textarea ref={element=>{field=element;props.input(element);}} aria-label={t("質問")} disabled={props.disabled}
      aria-autocomplete="list" aria-controls={items().length ? id : undefined} aria-activedescendant={items().length ? id+"-"+index() : undefined}
      onCompositionStart={()=>{field.dataset.composing="true";props.compose(true);show(false);}}
      onCompositionEnd={()=>{endComposition();update();}}
      onBlur={()=>{endComposition();show(false);}} onFocus={()=>show(true)} onKeyDown={keyDown} onInput={event=>{
        if (!field.dataset.composing && !event.isComposing) update();
      }} placeholder={props.meeting ? t("この会議について質問…") : t("質問を入力…")}/>
    <Show when={items().length}><div class="chat-commands" id={id} ref={list} popover="manual" role="listbox" aria-label={t("コマンドとスキル")}>
      <For each={items()}>{(item,offset)=><button type="button" role="option" id={id+"-"+offset()} tabindex={-1}
        aria-selected={index()===offset() ? "true" : "false"} onMouseDown={event=>event.preventDefault()} onClick={()=>choose(item)}>
        <span><bdi>{item.name}</bdi><small>{item.label}</small></span><Show when={index()===offset()}><CornerDownLeft/></Show>
      </button>}</For>
    </div></Show>
    <Show when={plugin()} keyed>{item=><PluginInsertion api={props.api} command={item.command} prompt={item.viaSlash ? "" : props.prompt} disabled={props.disabled} close={()=>preview(undefined)}
      insert={value=>{props.reset();props.edit(value);preview(undefined);field.focus();}}/>}</Show>
  </>;
}
