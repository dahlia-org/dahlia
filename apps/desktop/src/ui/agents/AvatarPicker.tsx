import { useId, useRef, useState } from "react";
import { Check, Pencil, X } from "lucide-react";
import { avatarColors, avatarFor, mascots, type AgentAvatar as Appearance } from "../../contract/agent-avatar";
import type { AgentIdentity } from "../../contract/assistant";
import { translate } from "../language";
import { AgentAvatar } from "./AgentAvatar";

const swatches = ["空色","白","ラベンダー","ピンク","アプリコット","レモン","若草色","ミント","青みのグレー"] as const;

export function AvatarPicker({agent,change}:{agent:AgentIdentity; change:(value:Appearance)=>void}) {
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const [open,setOpen] = useState(false);
  const [original] = useState(()=>avatarFor(agent));
  const current = avatarFor(agent);
  const colors:string[] = [...avatarColors];
  if (!colors.includes(original.color)) colors.push(original.color);
  function close() {
    setOpen(false);
    trigger.current?.focus();
  }
  return <div className="avatar-picker" onKeyDown={event=>{
    if (open && event.key==="Escape" && !event.nativeEvent.isComposing) {
      event.preventDefault();
      event.stopPropagation();
      close();
    }
  }}>
    <button type="button" className="avatar-trigger" ref={trigger} aria-label={translate("アイコンを変更")} aria-expanded={open} aria-controls={open ? id : undefined} onClick={()=>setOpen(!open)}>
      <AgentAvatar profile={agent}/><Pencil/>
    </button>
    {open && <section id={id} className="avatar-options" aria-label={translate("アイコンを変更")}>
      <div className="avatar-heading"><b>{translate("マスコット")}</b>
        <button type="button" className="quiet" aria-label={translate("アイコン選択を閉じる")} onClick={close}><X/></button>
      </div>
      <div className="avatar-choices" role="radiogroup" aria-label={translate("マスコット")}>
        {mascots.map(mascot=>{
          const avatar = `mascot:${mascot}` as const;
          return <label key={mascot}>
            <input type="radio" name={`${id}-mascot`} aria-label={translate("マスコット {0}",mascot)} value={mascot}
              checked={current.avatar===avatar} onChange={()=>change({...current,avatar})}/>
            <AgentAvatar profile={{name:agent.name,avatar,color:current.color}}/>
            {current.avatar===avatar && <Check/>}
          </label>;
        })}
      </div>
      <b>{translate("背景色")}</b>
      <div className="avatar-colors" role="radiogroup" aria-label={translate("背景色")}>
        {colors.map((color,index)=>{
          const name = translate(swatches[index] ?? "元の色");
          return <label key={color} aria-description={name} style={{backgroundColor:color}}>
            <input type="radio" name={`${id}-color`} aria-label={name} value={color} checked={color===current.color}
              onChange={()=>change({...current,color})}/>
            {color===current.color && <Check/>}
          </label>;
        })}
      </div>
    </section>}
  </div>;
}
