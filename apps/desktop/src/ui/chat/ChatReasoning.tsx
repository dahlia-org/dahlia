import { Brain, Check } from "lucide-react";
import type { ModelChoice, Thinking } from "../../contract/provider";
import { translate } from "../language";
import { intensity } from "../reasoning";

type Props={
  name:string; choice:ModelChoice; steps:(Thinking|undefined)[];
  close:()=>void; change:(value:ModelChoice)=>Promise<boolean>;
};

export function ChatReasoning({name,choice,steps,close,change}:Props) {
  return <div className="chat-reasoning" role="group" aria-label={translate("推論強度")} aria-description={name}>
    <div className="chat-model-heading"><span><Brain aria-hidden/>{translate("推論強度")}</span></div>
    {steps.map(thinking=><button type="button" className="quiet" key={thinking ?? "auto"}
      data-max={thinking==="max"} aria-pressed={choice.thinking===thinking}
      onClick={async()=>{if (choice.thinking===thinking || await change({...choice,thinking})) close();}}>
      {thinking==="max" && <span className="reasoning-streaks" aria-hidden><b/><b/><b/><b/></span>}
      {thinking ? translate(intensity[thinking]) : translate("自動")}
      {choice.thinking===thinking && <Check aria-hidden/>}
    </button>)}
  </div>;
}
