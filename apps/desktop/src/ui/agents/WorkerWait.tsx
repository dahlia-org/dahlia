import { Timer } from "lucide-react";
import { translate } from "../language";
import { useClock } from "../useClock";

type Props={item:{title:string}; deadline:number; stop:()=>void; busy:boolean; children?:React.ReactNode};

export function WorkerWait({item,deadline,stop,busy,children}:Props) {
  const now=useClock("second");
  return <section className="worker-wait" aria-label={translate("タスクの結果を待っています")}>
    <Timer aria-hidden="true"/>
    <div><strong role="status">{translate("タスクの結果を待っています")}</strong>
      <bdi>{item.title}</bdi></div>
    <span role="timer">{translate("残り {0} 秒",Math.max(0,Math.ceil((deadline-now)/1000)))}</span>
    <button className="quiet" disabled={busy} onClick={stop} aria-description={translate("タスクはそのまま続きます。")}>{translate("待機だけ終了")}</button>
    {children}
  </section>;
}
