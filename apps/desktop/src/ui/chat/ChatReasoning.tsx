import { useEffectEvent, useLayoutEffect, useRef, useState } from "react";
import { ChevronRight } from "lucide-react";
import type { ModelChoice, Thinking } from "../../contract/provider";
import { translate } from "../language";
import { intensity, modelName } from "../reasoning";

type Props={
  name:string; choice:ModelChoice; steps:(Thinking|undefined)[];
  showModels:()=>void; change:(value:ModelChoice)=>Promise<boolean>;
};

export function ChatReasoning({name,choice,steps,showModels,change}:Props) {
  const range=useRef<HTMLInputElement>(null);
  const [preview,setPreview]=useState<number>();
  const pending=useRef<{index:number;previous:ModelChoice} | undefined>(undefined);
  const index=preview ?? steps.indexOf(choice.thinking);
  const level=steps[index];
  const label=level ? translate(intensity[level]) : translate("自動");
  const last=steps.length-1;
  useLayoutEffect(()=>{
    const saved=pending.current;
    if (saved && saved.previous!==choice && saved.index===steps.indexOf(choice.thinking)) {
      pending.current=undefined;
      setPreview(current=>current===saved.index ? undefined : current);
    }
  },[choice,steps]);
  const commit=useEffectEvent(async()=>{
    const index=range.current!.valueAsNumber;
    if (index===(pending.current?.index ?? steps.indexOf(choice.thinking))) {
      if (!pending.current) setPreview(undefined);
      return;
    }
    const next={index,previous:choice};
    pending.current=next;
    setPreview(index);
    if (!await change({...choice,thinking:steps[index]}) && pending.current===next) {
      pending.current=undefined;
      setPreview(undefined);
    }
  });
  useLayoutEffect(()=>{
    const input=range.current!;
    input.focus({preventScroll:true});
    input.addEventListener("change",commit);
    return ()=>input.removeEventListener("change",commit);
  },[]);

  return <div className="chat-reasoning" data-max={level==="max"}>
    <strong>{label}</strong>
    <button className="quiet reasoning-model" type="button" aria-description={modelName(choice)} onClick={showModels}
      aria-label={`${translate("モデルを選択")} · ${name}`}><bdi>{name}</bdi><ChevronRight aria-hidden/></button>
    <div className="reasoning-slider">
      <div className="reasoning-track" aria-hidden>
        <div className="reasoning-fill" style={{width:`${index/last*100}%`}}/>
        {steps.map((step,position)=><i key={step ?? "auto"} data-filled={position<=index} style={{left:`${position/last*100}%`}}/>)}
      </div>
      <input ref={range} type="range" min={0} max={last} step={1} value={index} aria-label={translate("推論強度")} aria-valuetext={label}
        onChange={event=>setPreview(event.currentTarget.valueAsNumber)} onKeyDown={event=>{
          if (event.key==="Enter") event.preventDefault();
        }}/>
    </div>
  </div>;
}
