import { useId, useLayoutEffect, useRef, useState, type KeyboardEvent, type RefObject } from "react";
import { CornerDownLeft } from "lucide-react";
import type { PluginCommand } from "../../contract/chat-plugins";
import { translate } from "../language";

type Item = {name:string; label:string; plugin?:PluginCommand};
type Field = RefObject<HTMLTextAreaElement|null>;
type Props = {
  field:Field; disabled:boolean; prompt:string; meeting:boolean; skills:Item[]; canCompact:boolean;
  plugins:PluginCommand[]; preview:(item:PluginCommand)=>void;
  edit:(value:string)=>void; command:(name:string)=>void; send:(reverse:boolean)=>void;
};

export function matchingCommands(input:string, skills:Item[], canCompact=false, plugins:PluginCommand[]=[]):Item[] {
  if (!/^\/[^\s]*$/.test(input)) return [];
  const normalize = (value:string)=>value.normalize("NFKC").toLowerCase();
  const term = normalize(input.slice(1));
  return [
    {name:"/clear",label:translate("新しいセッション")},
    ...(canCompact ? [{name:"/compact",label:translate("会話を圧縮")}] : []),
    {name:"/learn",label:translate("手順を提案")},
    ...skills.map(({name,label})=>({name:`/skill:${name}`,label})),
    ...plugins.map(plugin => ({name:`/plugin:${plugin.name}`,plugin,
      label:`${plugin.plugin} · ${translate(plugin.kind === "skill" ? "スキル" : "プロンプト")} · ${plugin.description}`})),
  ].filter(({name,label})=>normalize(`${name} ${label}`).includes(term)).slice(0,50);
}

export function QuestionField({field,disabled,prompt,meeting,skills,plugins,preview,edit,command,send,canCompact}:Props) {
  const id = useId();
  const [visible,show] = useState(false);
  const [active,highlight] = useState(0);
  const items = visible && !disabled ? matchingCommands(prompt,skills,canCompact,plugins) : [];
  const index = Math.min(active,items.length-1);
  function choose(item:Item) {
    show(false);
    if (item.plugin) preview(item.plugin);
    else command(item.name);
  }
  function keyDown(event:KeyboardEvent<HTMLTextAreaElement>) {
    if (event.nativeEvent.isComposing || event.keyCode===229) return;
    if (event.key==="Enter" && !event.shiftKey && !event.altKey && !event.ctrlKey && (event.metaKey || !items.length)) {
      event.preventDefault();
      event.stopPropagation();
      show(false);
      if (!event.repeat) send(event.metaKey);
      return;
    }
    if (!items.length || event.shiftKey || event.ctrlKey || event.metaKey || event.altKey) return;
    switch (event.key) {
      case "ArrowDown": highlight((index+1)%items.length); break;
      case "ArrowUp": highlight((index+items.length-1)%items.length); break;
      case "Tab": case "Enter": choose(items[index]); break;
      case "Escape": show(false); break;
      default: return;
    }
    event.preventDefault();
    event.stopPropagation();
  }
  return <>
    <textarea ref={field} value={prompt} aria-label={translate("質問")} disabled={disabled} aria-autocomplete="list"
      aria-controls={items.length ? id : undefined} aria-activedescendant={items.length ? `${id}-${index}` : undefined}
      onBlur={()=>show(false)} onFocus={()=>show(true)} onKeyDown={keyDown} onChange={event=>{
        edit(event.target.value);
        highlight(0);
        show(true);
      }} placeholder={meeting ? translate("この会議について質問…") : translate("質問を入力…")}/>
    {!!items.length && <Suggestions id={id} field={field} items={items} index={index} choose={choose}/>}
  </>;
}

function Suggestions({id,field,items,index,choose}:{id:string;field:Field;items:Item[];index:number;choose:(item:Item)=>void}) {
  const list = useRef<HTMLDivElement>(null);
  useLayoutEffect(()=>{
    const popup = list.current!, anchor = field.current!;
    function position() {
      const rect = anchor.getBoundingClientRect();
      const above = rect.top>=Math.min(260,innerHeight-rect.bottom);
      popup.style.left = `${Math.max(8,Math.min(rect.left, innerWidth-popup.offsetWidth-8))}px`;
      popup.style.maxHeight = `${Math.max(64,Math.min(260,(above ? rect.top : innerHeight-rect.bottom)-16))}px`;
      popup.style.top = `${above ? rect.top-popup.offsetHeight-6 : rect.bottom+6}px`;
    }
    popup.showPopover();
    const observer = new ResizeObserver(position);
    observer.observe(popup);
    observer.observe(anchor);
    position();
    window.addEventListener("resize",position);
    window.addEventListener("scroll",position,true);
    return ()=>{
      observer.disconnect();
      window.removeEventListener("resize",position);
      window.removeEventListener("scroll",position,true);
      popup.hidePopover();
    };
  },[field]);
  useLayoutEffect(()=>{list.current?.children[index]?.scrollIntoView({block:"nearest"});},[index,items.length]);
  return <div className="chat-commands" id={id} ref={list} popover="manual" role="listbox" aria-label={translate("コマンドとスキル")}>
    {items.map((item,offset)=><button key={item.plugin?.id ?? item.name} id={`${id}-${offset}`} role="option" type="button" tabIndex={-1}
      aria-selected={index===offset} onMouseDown={event=>event.preventDefault()} onClick={()=>choose(item)}>
      <span><bdi>{item.name}</bdi><small>{item.label}</small></span>{index===offset && <CornerDownLeft/>}
    </button>)}
  </div>;
}
