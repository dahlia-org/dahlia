import { useEffect, useRef, useState } from "react";
import { ChevronsUpDown, Info, Monitor } from "lucide-react";
import {
  DropdownMenu, DropdownMenuContent, DropdownMenuLabel, DropdownMenuRadioGroup,
  DropdownMenuRadioItem, DropdownMenuSeparator, DropdownMenuTrigger,
} from "../../lib/components/ui/dropdown-menu";
import { Popover, PopoverContent, PopoverTrigger } from "../../lib/components/ui/popover";
import type { Client } from "../contract/api";
import type { CaptureWindow, RecordingJob, WindowTarget } from "../contract/media";
import { requestError, translate } from "./language";

type Props = {
  api: Pick<Client, "captureWindows" | "startAutomatic" | "stopAutomatic">;
  job: RecordingJob;
  act: (request: Promise<void>) => void;
};

function windowKey(window: WindowTarget) {
  return `${window.pid}:${window.id}`;
}

export function CaptureTarget({api, job, act}: Props) {
  const {recording, automatic, canvasThread, analyzeCaptures} = job;
  const trigger = useRef<HTMLButtonElement>(null);
  const [open, setOpen] = useState(false);
  useEffect(() => setOpen(false), [recording, automatic?.id]);
  const [windows, setWindows] = useState<CaptureWindow[]>([]);
  const [status, setStatus] = useState("");
  const selected = automatic?.window ? windowKey(automatic.window) : automatic?.target ?? "off";
  const current = windows.find(item => windowKey(item) === selected);
  const off = translate("未設定");
  const display = translate("主画面全体");
  const label = selected === "off" ? off : selected === "display" ? display :
    selected === "selecting" ? translate("ウィンドウを確認中…") : current?.name ?? translate("ウィンドウ");

  const load = open ? "menu" : automatic?.window && !current ? "label" : undefined;
  useEffect(() => {
    if (!load) return;
    let closed = false;
    setStatus(translate("ウィンドウを確認中…"));
    void api.captureWindows({recording}).then(items => {
      if (closed) return;
      setWindows(items);
      setStatus("");
    }, error => {
      if (!closed) setStatus(requestError(error));
    });
    return () => { closed = true; };
  }, [api, recording, load, automatic?.id, selected]);

  function choose(value: string) {
    if (value === selected) return;
    if (value === "off") {
      if (automatic) act(api.stopAutomatic({recording, capture:automatic.id}));
      return;
    }
    const item = windows.find(window => windowKey(window) === value);
    if (value !== "display" && !item) return;
    act(api.startAutomatic({recording, expected:automatic?.id, target:item ? {id:item.id,pid:item.pid} : "display"}));
  }

  return <div className="capture-target">
    <Monitor/>{translate("画面")}
    <Popover>
      <PopoverTrigger aria-label={translate("自動スクリーンショット")}><Info/></PopoverTrigger>
      <PopoverContent className="capture-help" sideOffset={5} collisionPadding={8}>
        <p>{translate("対象を選ぶと自動撮影が始まります。「未設定」で停止します。")}</p>
        <p>{translate("通知やほかのアプリを含む主画面全体が保存されます。")}</p>
        <p>{translate("選んだウィンドウを閉じても、主画面全体の撮影には切り替わりません。")}</p>
      </PopoverContent>
    </Popover>
    <DropdownMenu modal={false} open={open} onOpenChange={setOpen}>
      <DropdownMenuTrigger ref={trigger}
        onPointerDown={event=>{ if (event.button === 0) event.preventDefault(); }}
        onClick={event=>{ if (!event.ctrlKey) setOpen(value=>!value); }}
        className="capture-choice" data-target={automatic?.target ?? "off"} aria-label={translate("撮影対象を選択")} aria-description={label}>
        <span className="truncate">{label}</span><ChevronsUpDown/>
      </DropdownMenuTrigger>
      <DropdownMenuContent className="capture-menu" align="end" sideOffset={4} collisionPadding={8}
        onPointerDownOutside={event=>{ if (trigger.current?.contains(event.target as Node)) event.preventDefault(); }}
        onCloseAutoFocus={event=>{
          if (trigger.current?.ariaExpanded === "true") event.preventDefault();
        }}>
        {canvasThread && <DropdownMenuLabel>{translate("新しい画像はライブ Canvas にも送信されます。")}</DropdownMenuLabel>}
        {analyzeCaptures && <DropdownMenuLabel>{translate("撮影画像を AI に送信")}</DropdownMenuLabel>}
        <DropdownMenuRadioGroup value={selected} onValueChange={choose}>
          <DropdownMenuRadioItem value="off">{off}</DropdownMenuRadioItem>
          <DropdownMenuSeparator/>
          <DropdownMenuRadioItem value="display">{display}</DropdownMenuRadioItem>
          <DropdownMenuSeparator/>
          {status ? <DropdownMenuLabel>{status}</DropdownMenuLabel> : windows.map(item =>
            <DropdownMenuRadioItem key={windowKey(item)} value={windowKey(item)}>
              <span className="truncate">{item.name}</span>
            </DropdownMenuRadioItem>)}
        </DropdownMenuRadioGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  </div>;
}
