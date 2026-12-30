import { useRef } from "react";
import { Image, ImageOff } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Shot } from "../../contract/media";
import { useShotPreview } from "../images/useShotPreview";
import { translate } from "../language";

type Controls = {api: Pick<Client, "image">; id: string; visit: (shot:string) => void; disabled: boolean};

export function Reference({api, id, shot, number, alt, visit, disabled}: Controls & {shot:Shot; number?:number; alt?:string}) {
  const ref = useRef<HTMLButtonElement>(null);
  const preview = useShotPreview(api, id, shot, ref);
  const label = number ? translate("画像 {0} を表示", number) : alt || translate("参照画像");
  return <button type="button" ref={ref} className={number ? undefined : "summary-image"} aria-label={label} aria-description={preview?.failure || shot.caption || label}
    onClick={() => visit(shot.id)} disabled={disabled}>
    {preview?.src ? <img src={preview.src} alt="" onLoad={number ? undefined : ()=>{
      const button=ref.current;
      if (button) button.style.setProperty("--preview-height",button.getBoundingClientRect().height+"px");
    }}/> : preview?.failure ? <ImageOff/> : <Image/>}
    {number && <span>{number}</span>}
  </button>;
}

export function SummaryReferences({references, shots, ...controls}: Controls & {references:string[]; shots:Shot[]}) {
  const visible = new Map(shots.filter(shot => !shot.hidden).map(shot => [shot.id, shot]));
  if (!references.some(id => visible.has(id))) return null;
  return <section className="summary-references" aria-label={translate("参照画像")}>
    <h3>{translate("参照画像")}</h3>
    <div>{references.map((id, index) => {
      const shot = visible.get(id);
      return shot && <Reference key={`${index}:${id}`} {...controls} shot={shot} number={index + 1}/>;
    })}</div>
  </section>;
}
