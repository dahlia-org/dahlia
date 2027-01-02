import { createEffect, createSignal } from "solid-js";
import { AudioLines, Captions, ImageIcon, Layers, Scan, Sparkles, TextAlignStart, Video } from "@lucide/solid";
import { createLanguage, createTranslator } from "../language";
import { settingPages, type SettingLabel } from "../../contract/setting-navigation";
import { observeProcessingFlow, processingSources, processingStages, workspaceStep, workspaceSteps, type ProcessingPage } from "./meeting-processing";
import "./meeting-processing.css";

const icons = {
  audio:AudioLines, video:Video, subtitles:Captions, recording:TextAlignStart, screenshots:Scan,
  workspace:Layers, generation:Sparkles, vision:ImageIcon,
};

type Props = {active:ProcessingPage; select:(page:ProcessingPage)=>void; focus:boolean};

export function MeetingProcessingFlow(props:Props) {
  let grid!:HTMLDivElement;
  const [paths,setPaths]=createSignal<string[]>([]);
  const current=createLanguage(),translate=createTranslator();
  const hint=()=>translate("図の項目をクリックすると、下に設定が表示されます。");
  createEffect(()=>props.focus,focus=>observeProcessingFlow(grid,focus,setPaths));

  function node(page:ProcessingPage, label:SettingLabel, timing?:SettingLabel) {
    const Icon = icons[page];
    return <button type="button" data-node={page} data-page={page} aria-pressed={props.active===page ? "true" : "false"} aria-description={hint()}
      class={timing ? "processing-stage" : "processing-step"} onClick={()=>props.select(page)}>
      <Icon aria-hidden="true"/><span>{label[current()]}</span>{timing && <small>{timing[current()]}</small>}
    </button>;
  }

  return <div class="processing-hub">
    <header>
      <h2>{settingPages.recording[current()]}</h2>
      <p>{translate("音声と映像のデータ処理を設定します。")}</p>
    </header>
    <h3 id="processing-flow-title">{translate("ミーティングのデータ処理")}</h3>
    <div class="processing-flow">
      <div class="processing-grid" ref={grid} role="group" aria-labelledby="processing-flow-title">
        {processingSources.map(({id,label})=>{
          const Icon = icons[id];
          return <span class="processing-source" data-node={id} data-source={id}><Icon aria-hidden="true"/>{label[current()]}</span>;
        })}
        {processingStages.map(stage=>node(stage.page,stage.label,stage.timing))}
        <button type="button" class="processing-workspace" data-page={workspaceStep.page} aria-pressed={props.active===workspaceStep.page ? "true" : "false"}
          aria-description={hint()} onClick={()=>props.select(workspaceStep.page)}>
          <Layers aria-hidden="true"/><span>{workspaceStep.label[current()]}</span>
        </button>
        <span class="processing-workspace-spacer" aria-hidden="true"><Layers/>{workspaceStep.label[current()]}</span>
        {workspaceSteps.map(step=>node(step.page,step.label))}
        <svg class="processing-arrows" aria-hidden="true"><path d={paths().join("")}/></svg>
      </div>
    </div>
    <p class="processing-hint">{hint()}</p>
  </div>;
}
