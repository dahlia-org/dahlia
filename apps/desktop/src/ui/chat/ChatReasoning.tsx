import { useState } from "react";
import type { ModelChoice, Thinking } from "../../contract/provider";
import { translate } from "../language";
import { intensity } from "../reasoning";

type Props={
  name:string; choice:ModelChoice; steps:(Thinking|undefined)[];
  change:(value:ModelChoice)=>Promise<boolean>;
};

export function ChatReasoning({name,choice,steps,change}:Props) {
  const [preview,setPreview]=useState<number>();
  const index=preview ?? steps.indexOf(choice.thinking);
  const level=steps[index];
  const label=index<0 ? translate("利用不可") : level ? translate(intensity[level]) : translate("自動");
  const last=steps.length-1;

  // React's onChange previews every tick. Native change commits once on release or a keyboard step.
  function connect(input:HTMLInputElement|null) {
    if (!input) return;
    const commit=()=>{
      const thinking=steps[input.valueAsNumber];
      setPreview(undefined);
      if (thinking!==choice.thinking) void change({...choice,thinking});
    };
    input.addEventListener("change",commit);
    return ()=>input.removeEventListener("change",commit);
  }

  return <div className="chat-reasoning" data-max={level==="max"}>
    <span>{label}</span>
    <div className="effort-slider">
      <div className="effort-track" aria-hidden>
        <div className="effort-fill" style={{width:Math.max(0,index)/last*100+"%"}}>
          {level==="max" && <span className="reasoning-streaks"><b/><b/><b/><b/></span>}
        </div>
        {steps.map((step,i)=><i key={step ?? "auto"} data-filled={i<=index}/>)}
      </div>
      <input ref={connect} type="range" min={0} max={last} step={1} value={Math.max(0,index)}
        aria-label={translate("推論強度")} aria-description={name} aria-valuetext={label}
        onChange={event=>setPreview(event.currentTarget.valueAsNumber)} onPointerCancel={()=>setPreview(undefined)}/>
    </div>
  </div>;
}
