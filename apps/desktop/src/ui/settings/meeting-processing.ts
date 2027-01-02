import type { SettingLabel, SettingsPage } from "../../contract/setting-navigation";

export type ProcessingSource = "audio" | "video";
export type ProcessingPage = Extract<SettingsPage,"subtitles" | "recording" | "screenshots" | "generation" | "vision" | "workspace">;

const duringRecording = {ja:"録音中", en:"During recording"};

export const processingSources = [
  {id:"audio", label:{ja:"音声", en:"Audio"}},
  {id:"video", label:{ja:"映像", en:"Video"}},
] as const satisfies readonly {id:ProcessingSource; label:SettingLabel}[];

export const processingStages = [
  {page:"subtitles", label:{ja:"ライブ字幕", en:"Live captions"}, timing:duringRecording, source:"audio"},
  {page:"recording", label:{ja:"文字起こし", en:"Transcription"}, timing:{ja:"録音後", en:"After recording"}, source:"audio"},
  {page:"screenshots", label:{ja:"スクリーンショット取得", en:"Screenshot capture"}, timing:duringRecording, source:"video"},
] as const satisfies readonly {page:ProcessingPage; label:SettingLabel; timing:SettingLabel; source:ProcessingSource}[];

export const workspaceStep = {page:"workspace", label:{ja:"ワークスペースの設定", en:"Workspace settings"}} as const;

export const workspaceSteps = [
  {page:"generation", label:{ja:"要約生成", en:"Summary generation"}, input:"recording"},
  {page:"vision", label:{ja:"画像認識（検索用）", en:"Image recognition (search)"}, input:"screenshots"},
] as const satisfies readonly {page:ProcessingPage; label:SettingLabel; input:ProcessingPage}[];

export const processingPages:ProcessingPage[] = [...processingStages.map(stage=>stage.page),workspaceStep.page,...workspaceSteps.map(step=>step.page)];

export function isProcessingPage(page:SettingsPage): page is ProcessingPage {
  return (processingPages as SettingsPage[]).includes(page);
}

export const processingEdges:[ProcessingSource | ProcessingPage, ProcessingPage][] = [
  ...processingStages.map(stage=>[stage.source,stage.page] as [ProcessingSource,ProcessingPage]),
  ...workspaceSteps.map(step=>[step.input,step.page] as [ProcessingPage,ProcessingPage]),
];

type Box = {left:number; top:number; right:number; bottom:number};

export function connector(from:Box,to:Box) {
  const round = (value:number)=>Math.round(value*10)/10;
  const [x1,y1,x2,y2] = [from.right+6,(from.top+from.bottom)/2,to.left-6,(to.top+to.bottom)/2].map(round) as [number,number,number,number];
  const line = Math.abs(y1-y2)<1 ? `M${x1} ${y1}H${x2}` : `M${x1} ${y1}H${round((x1+x2)/2)}V${y2}H${x2}`;
  return `${line}M${x2-5} ${y2-4}L${x2} ${y2}L${x2-5} ${y2+4}`;
}

export function observeProcessingFlow(element:HTMLDivElement,focus:boolean,setPaths:(value:string[])=>void) {
  const selected = element.querySelector<HTMLElement>('[aria-pressed="true"]');
  const flow = element.parentElement;
  if (selected && flow) {
    if (focus) selected.focus({preventScroll:true});
    const bounds = flow.getBoundingClientRect();
    const button = selected.getBoundingClientRect();
    if (button.left < bounds.left) flow.scrollLeft += button.left - bounds.left;
    else if (button.right > bounds.right) flow.scrollLeft += button.right - bounds.right;
  }
  function measure() {
    const origin = element.getBoundingClientRect();
    const box = (id:string) => {
      const rect = element.querySelector(`[data-node="${id}"]`)?.getBoundingClientRect();
      return rect && {left:rect.left-origin.left, top:rect.top-origin.top, right:rect.right-origin.left, bottom:rect.bottom-origin.top};
    };
    setPaths(processingEdges.flatMap(([from,to])=>{
      const start = box(from), end = box(to);
      return start && end ? [connector(start,end)] : [];
    }));
  }
  measure();
  const observer = new ResizeObserver(measure);
  observer.observe(element);
  for (const node of element.querySelectorAll("[data-node]")) observer.observe(node);
  return ()=>observer.disconnect();
}
