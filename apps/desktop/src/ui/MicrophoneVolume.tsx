import { useId, useRef, useState } from "react";
import { ArrowUpRight, AudioLines, X } from "lucide-react";
import type { Microphone, MicrophoneRequests } from "../contract/media";
import type { RequestClient } from "../contract/request";
import { translate, type Message } from "./language";

type Props = {
  api: RequestClient<MicrophoneRequests>;
  devices?: Microphone[];
  selected: string;
  refresh: () => Promise<void>;
  disabled?: boolean;
};

export function MicrophoneVolume({devices, selected, ...props}: Props) {
  const device = devices?.find(item => selected ? item.id === selected : item.isDefault);
  if (!device?.builtInVolume) return null;
  return <VolumePopover key={JSON.stringify([selected,device.id])} {...props} id={device.id}
    useDefault={!selected} volume={device.builtInVolume}/>;
}

type VolumeProps = Pick<Props, "api" | "refresh" | "disabled"> & {
  id: string;
  useDefault: boolean;
  volume: NonNullable<Microphone["builtInVolume"]>;
};

function VolumePopover({api, refresh, disabled, id, useDefault, volume}: VolumeProps) {
  const popover = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const [draft,setDraft] = useState<{base:number; percent:number}>();
  const [busy,setBusy] = useState(false);
  const [error,setError] = useState<Message>();
  const expected = volume.value;
  const current = expected === undefined ? undefined : Math.round(expected * 100);
  const percent = draft && draft.base === expected ? draft.percent : current;
  const adjustable = volume.adjustable && expected !== undefined;
  const title = translate("内蔵マイクの入力音量");

  async function apply() {
    if (busy || disabled || !adjustable || percent === undefined || percent === current) return;
    setBusy(true);
    setError(undefined);
    try {
      await api.setInputVolume({id,useDefault,expected,value:percent / 100});
    } catch {
      setError("入力音量を変更できませんでした。現在の値を確認してください。");
    } finally {
      await refresh();
      setDraft(undefined);
      setBusy(false);
    }
  }

  return <>
    <button type="button" className="volume-trigger" ref={trigger} disabled={disabled} popoverTarget={popover}
      aria-label={title}><AudioLines aria-hidden/></button>
    <div className="microphone-volume" role="group" aria-label={title} id={popover} popover="auto"
      onToggle={event=>{
        setDraft(undefined);
        setError(undefined);
        if (event.newState !== "open") return;
        void refresh();
        const panel = event.currentTarget;
        const anchor = trigger.current!.getBoundingClientRect();
        panel.style.left = `${Math.max(8,Math.min(anchor.right,innerWidth-8)-panel.offsetWidth)}px`;
        const top = anchor.bottom+6+panel.offsetHeight < innerHeight-8 ? anchor.bottom+6 : anchor.top-panel.offsetHeight-6;
        panel.style.top = `${Math.max(panel.closest(".recording-panel") ? 39 : 8,top)}px`;
        panel.querySelector<HTMLElement>("input:enabled, .sound-settings:enabled")?.focus({preventScroll:true});
      }}>
      <div className="volume-title"><strong>{title}</strong>
        <button type="button" aria-label={translate("閉じる")} popoverTarget={popover} popoverTargetAction="hide"><X aria-hidden/></button>
      </div>
      {percent !== undefined && <div className="volume-level">
        <input type="range" min="0" max="100" step="1" value={percent} disabled={!adjustable || disabled || busy}
          aria-label={title} aria-valuetext={`${percent}%`} aria-describedby={`${popover}-scope`}
          onChange={event=>{ if (expected !== undefined) setDraft({base:expected,percent:event.target.valueAsNumber}); }}/>
        <output>{percent}%</output>
      </div>}
      <p id={`${popover}-scope`}>{translate(adjustable ? "Mac 全体の入力音量が変わります。" : "このマイクの入力音量は変更できません。")}</p>
      {error && <p role="alert">{translate(error)}</p>}
      <div className="volume-actions">
        <button type="button" className="sound-settings" onClick={()=>void api.openSoundInput({}).catch(()=>setError("システム設定を開けませんでした。"))}>
          {translate("サウンド設定")}<ArrowUpRight aria-hidden/>
        </button>
        {adjustable && <button type="button" className="apply-volume" aria-busy={busy} disabled={disabled || busy || percent === current}
          onClick={()=>void apply()}>{translate(busy ? "変更中…" : "変更を適用")}</button>}
      </div>
    </div>
  </>;
}
