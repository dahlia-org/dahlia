import type { DeviceRequests, InputSelection, RecordingControls, RecordingJob } from "../contract/media";
import type { ShellLanguage } from "./shell-language";

type Devices = DeviceRequests["microphones"]["response"];
type Change = RecordingControls["changeInput"]["params"];
type Item = {type:"normal"; label:string; enabled:boolean; checked?:boolean; action?:string} | {type:"divider"};

export class TrayInputs {
  private devices?:Devices;
  private recording?:string;
  private generation=0;
  private commands=new Map<string,Change>();
  private reload?:string;
  private failed=false;

  constructor(private load:()=>Promise<Devices>, private refresh:()=>void, private text:ShellLanguage["text"]) {}

  private async discover() {
    const current=++this.generation;
    try {
      const devices=await Promise.resolve().then(()=>this.load());
      if (current!==this.generation) return;
      this.devices=devices;
      this.failed=false;
    } catch {
      if (current!==this.generation) return;
      this.devices=undefined;
      this.failed=true;
    }
    this.refresh();
  }

  menu(job?:RecordingJob) {
    this.commands.clear();
    this.reload=undefined;
    if (job?.phase!=="recording" || !job.inputs || !job.source) {
      this.recording=undefined;
      this.generation++;
      this.devices=undefined;
      this.failed=false;
      return;
    }
    const {inputs,recording,source}=job;
    if (this.recording!==recording) {
      this.recording=recording;
      this.devices=undefined;
      this.failed=false;
      void this.discover();
    }
    const enabled=!inputs.pending && !job.recovery?.pending;
    const mic=source!=="system", system=source!=="mic";
    const key=crypto.randomUUID();
    const submenu:Item[]=[];
    const choice=(label:string, checked:boolean, selection?:InputSelection)=>{
      const action=`input:${key}:${submenu.length}`;
      const available=!!selection && enabled;
      if (selection && available) this.commands.set(action,{recording,expected:inputs.revision,...selection});
      submenu.push({type:"normal",label,checked,enabled:available,action});
    };
    choice(this.text("Mac の音声"),system,mic ? {source:"system",enabled:!system} : undefined);
    submenu.push({type:"divider"});
    choice(this.text("マイクをオフ"),!mic,mic && system ? {source:"mic",enabled:false} : undefined);
    const devices=[{id:"",name:this.text("システムのデフォルト")},...this.devices ?? []];
    for (const device of devices) {
      const selected=mic && inputs.microphone===device.id;
      choice(device.name,selected,selected ? undefined : {source:"mic",enabled:true,microphone:device.id});
    }
    if (mic && !devices.some(device=>device.id===inputs.microphone)) {
      choice(this.text(this.devices ? "指定した機器（未接続）" : "選択中のマイク"),true);
    }
    this.reload=`reload-inputs:${key}`;
    submenu.push({type:"divider"},{type:"normal",action:this.reload,enabled:true,
      label:this.text(this.failed ? "マイクの取得を再試行" : "マイク一覧を更新")});
    return {type:"normal" as const,label:this.text(inputs.pending ? "録音元を切り替え中…" : "録音元 · 今回のみ"),submenu};
  }

  select(action:string) {
    if (action && action===this.reload) void this.discover();
    return this.commands.get(action);
  }
}
