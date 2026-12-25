import type { SettingLabel } from "../../contract/setting-navigation";
import type { Category } from "./categories";

export type ProcessingSource = "audio" | "video";
export type ProcessingPage = Extract<Category,"subtitles" | "recording" | "screenshots" | "generation" | "vision" | "workspace">;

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

export function isProcessingPage(page:Category): page is ProcessingPage {
  return (processingPages as Category[]).includes(page);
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
