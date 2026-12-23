import type { Thinking } from "../contract/provider";
import { translate } from "./language";
import { intensity } from "./reasoning";

type Props = {
  levels?:readonly Thinking[]; value?:Thinking | ""; disabled?:boolean; setting?:string;
  change:(level?:Thinking)=>void; hint?:string;
};

export function ReasoningField({levels=[],value,disabled,setting,change,hint}:Props) {
  if (!value && !levels.some(level=>level!=="off")) return null;
  return <><label data-setting={setting}>{translate("推論強度")}
    <select value={value ?? ""} disabled={disabled} onChange={event=>change(levels.find(level=>level===event.target.value))}>
      <option value="">{translate("自動")}</option>
      {value && !levels.includes(value) && <option disabled value={value}>{translate(intensity[value])} · {translate("利用不可")}</option>}
      {levels.map(level=><option key={level} value={level}>{translate(intensity[level])}</option>)}
    </select>
  </label>{hint && <small>{hint}</small>}</>;
}
