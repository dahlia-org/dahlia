import { Check, Pencil, X } from "@lucide/solid";
import { createMemo, createSignal, Show, untrack } from "solid-js";
import { avatarColors, avatarFor, mascots, type AgentAvatar as Appearance } from "../../contract/agent-avatar";
import type { AgentIdentity } from "../../contract/assistant";
import { createTranslator } from "../language";
import { AgentAvatar } from "./AgentAvatar";

const swatches=["空色","白","ラベンダー","ピンク","アプリコット","レモン","若草色","ミント","青みのグレー"] as const;

export function AvatarPicker(props:{agent:AgentIdentity;change:(value:Appearance)=>void}) {
  const t=createTranslator();
  const [open,show]=createSignal(false);
  const current=createMemo(()=>avatarFor(props.agent));
  const colors=[...new Set([...avatarColors,untrack(current).color])];
  const id=crypto.randomUUID();
  let trigger!:HTMLButtonElement;
  function close() {show(false);trigger.focus();}
  return <div class="avatar-picker" onKeyDown={event=>{
    if (open() && event.key==="Escape" && !event.isComposing) {event.preventDefault();event.stopPropagation();close();}
  }}>
    <button type="button" class="avatar-trigger" ref={trigger} aria-label={t("アイコンを変更")}
      aria-expanded={open() ? "true":"false"} aria-controls={open() ? id:undefined} onClick={()=>show(!open())}>
      <AgentAvatar agent={props.agent}/><Pencil/>
    </button>
    <Show when={open()}><section id={id} class="avatar-options" aria-label={t("アイコンを変更")}>
      <div class="avatar-heading"><b>{t("マスコット")}</b>
        <button type="button" class="quiet" aria-label={t("アイコン選択を閉じる")} onClick={close}><X/></button>
      </div>
      <div class="avatar-choices" role="radiogroup" aria-label={t("マスコット")}>
        {mascots.map(mascot=>{
          const avatar=`mascot:${mascot}` as const;
          return <label>
            <input type="radio" name={id+"-mascot"} aria-label={t("マスコット {0}",mascot)} value={mascot}
              checked={current().avatar===avatar} onChange={()=>props.change({...current(),avatar})}/>
            <AgentAvatar agent={{id:"",name:props.agent.name,avatar,color:current().color}}/>
            {current().avatar===avatar && <Check/>}
          </label>;
        })}
      </div>
      <b>{t("背景色")}</b>
      <div class="avatar-colors" role="radiogroup" aria-label={t("背景色")}>
        {colors.map((color,index)=><label style={{"background-color":color}}>
          <input type="radio" name={id+"-color"} aria-label={t(swatches[index] ?? "元の色")} value={color} checked={color===current().color}
            onChange={()=>props.change({...current(),color})}/>
          {color===current().color && <Check/>}
        </label>)}
      </div>
    </section></Show>
  </div>;
}
